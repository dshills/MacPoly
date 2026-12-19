import Foundation
import simd

// MARK: - V3.7 Watertight Striped Coastal Lighthouse & Sea-Cliff Island Generators

public enum CoastalLighthouseGenerator {

    private static func appendRevolvedSolid(
        profileRY: [(r: Double, y: Double, slot: UInt32)],
        sides: Int,
        smooth: Bool = true,
        positions: inout [SIMD3<Double>],
        faceCounts: inout [UInt32],
        faceIndices: inout [UInt32],
        cornerUVs: inout [SIMD2<Float>],
        faceSlots: inout [UInt32],
        faceSmooth: inout [Bool]
    ) {
        guard profileRY.count >= 2 else { return }
        let n = max(8, sides)
        let step = (2.0 * .pi) / Double(n)
        var rings: [[UInt32]] = []
        var isPole: [Bool] = []
        for (rad, y, _) in profileRY {
            if rad <= 1e-5 {
                rings.append([UInt32(positions.count)])
                positions.append(SIMD3<Double>(0, y, 0))
                isPole.append(true)
            } else {
                var ring: [UInt32] = []
                ring.reserveCapacity(n)
                for i in 0..<n {
                    let a = Double(i) * step
                    ring.append(UInt32(positions.count))
                    positions.append(SIMD3<Double>(rad * cos(a), y, -rad * sin(a)))
                }
                rings.append(ring)
                isPole.append(false)
            }
        }
        let maxY = max(1e-4, profileRY.map(\.y).max() ?? 1.0)
        func uvFor(_ idx: UInt32, _ u: Double) -> SIMD2<Float> {
            SIMD2<Float>(Float(u), Float(positions[Int(idx)].y / maxY))
        }
        if !isPole[0] {
            let rev = Array(rings[0].reversed())
            faceCounts.append(UInt32(n)); faceSlots.append(profileRY[0].slot); faceSmooth.append(false)
            faceIndices.append(contentsOf: rev)
            for (k, idx) in rev.enumerated() { cornerUVs.append(uvFor(idx, Double(k) / Double(n))) }
        }
        for k in 0..<(rings.count - 1) {
            let slot = profileRY[k + 1].slot
            let pA = isPole[k], pB = isPole[k + 1]
            if pA && pB { continue }
            if pA {
                let pole = rings[k][0], hi = rings[k + 1]
                for i in 0..<n {
                    let next = (i + 1) % n
                    faceCounts.append(3); faceSlots.append(slot); faceSmooth.append(smooth)
                    faceIndices.append(contentsOf: [pole, hi[next], hi[i]])
                    cornerUVs.append(contentsOf: [uvFor(pole, Double(i) / Double(n)), uvFor(hi[next], Double(i + 1) / Double(n)), uvFor(hi[i], Double(i) / Double(n))])
                }
            } else if pB {
                let lo = rings[k], pole = rings[k + 1][0]
                for i in 0..<n {
                    let next = (i + 1) % n
                    faceCounts.append(3); faceSlots.append(slot); faceSmooth.append(smooth)
                    faceIndices.append(contentsOf: [lo[i], lo[next], pole])
                    cornerUVs.append(contentsOf: [uvFor(lo[i], Double(i) / Double(n)), uvFor(lo[next], Double(i + 1) / Double(n)), uvFor(pole, Double(i) / Double(n))])
                }
            } else {
                let lo = rings[k], hi = rings[k + 1]
                for i in 0..<n {
                    let next = (i + 1) % n
                    faceCounts.append(4); faceSlots.append(slot); faceSmooth.append(smooth)
                    faceIndices.append(contentsOf: [lo[i], lo[next], hi[next], hi[i]])
                    cornerUVs.append(contentsOf: [uvFor(lo[i], Double(i) / Double(n)), uvFor(lo[next], Double(i + 1) / Double(n)), uvFor(hi[next], Double(i + 1) / Double(n)), uvFor(hi[i], Double(i) / Double(n))])
                }
            }
        }
        if !isPole[rings.count - 1] {
            let top = rings[rings.count - 1]
            faceCounts.append(UInt32(n)); faceSlots.append(profileRY.last!.slot); faceSmooth.append(false)
            faceIndices.append(contentsOf: top)
            for (k, idx) in top.enumerated() { cornerUVs.append(uvFor(idx, Double(k) / Double(n))) }
        }
    }

    // MARK: - 1. Striped Coastal Lighthouse Tower (3 Material Slots: 0=WhiteMasonry, 1=CrimsonStripe/Cupola, 2=GlowingBeacon)

    /// Generates a watertight tapered striped coastal lighthouse with cantilevered gallery walkway, Fresnel lantern room, and cupola spire resting cleanly on `Y = 0`.
    public static func lighthouseTower(
        id: MeshID = MeshID(),
        height: Double = 9.5,
        baseRadius: Double = 1.45,
        topRadius: Double = 0.88,
        stripes: Int = 5,
        segments: Int = 28
    ) throws -> MeshHandle {
        let h = max(3.0, height)
        let rBase = max(0.4, baseRadius)
        let rTop = max(0.25, min(rBase * 0.92, topRadius))
        let stripeCount = max(2, min(9, stripes))
        let n = max(12, min(48, segments))

        let shaftTopY = h * 0.72
        let galleryY = shaftTopY + h * 0.045
        let lanternBotY = galleryY + h * 0.025
        let lanternTopY = h * 0.89
        let cupolaTopY = h * 0.97

        var profile: [(r: Double, y: Double, slot: UInt32)] = []
        // Base plinth (slot 0)
        profile.append((0.0, 0.0, 0))
        profile.append((rBase * 1.12, 0.0, 0))
        profile.append((rBase * 1.12, h * 0.05, 0))
        profile.append((rBase, h * 0.07, 0))

        // Alternating horizontal signal stripes climbing the tapered masonry tower (zero duplicate rings!)
        for s in 0..<stripeCount {
            let t1 = Double(s + 1) / Double(stripeCount)
            let y1 = h * 0.07 + t1 * (shaftTopY - h * 0.07)
            let r1 = rBase + (rTop - rBase) * t1
            let slot: UInt32 = (s % 2 == 0) ? 0 : 1
            profile.append((r1, y1, slot))
        }

        // Cantilevered stone corbel & iron gallery deck (slot 1: Crimson/Iron)
        profile.append((rTop * 1.38, galleryY - h * 0.015, 1))
        profile.append((rTop * 1.42, galleryY, 1))
        profile.append((rTop * 0.90, galleryY + 0.002, 1))
        profile.append((rTop * 0.84, lanternBotY, 1))

        // Glowing Fresnel Beacon Lantern Room Glass (slot 2)
        profile.append((rTop * 0.84, lanternTopY, 2))

        // Cupola eaves, curved red/copper dome, and lightning finial spire (slot 1)
        profile.append((rTop * 1.06, lanternTopY + 0.004, 1))
        profile.append((rTop * 0.98, lanternTopY + h * 0.02, 1))
        profile.append((rTop * 0.68, cupolaTopY - h * 0.03, 1))
        profile.append((rTop * 0.28, cupolaTopY, 1))
        profile.append((rTop * 0.07, h * 0.985, 1))
        profile.append((0.0, h, 1))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        appendRevolvedSolid(
            profileRY: profile,
            sides: n,
            smooth: true,
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )

        let built = try MeshHandle.buildFromRaw(
            id: id,
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        var mesh = (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        let faces = mesh.faces
        let smoothIDs = faces.enumerated().compactMap { idx, f in
            (idx < faceSmooth.count && faceSmooth[idx]) ? f.id : nil
        }
        if !smoothIDs.isEmpty {
            mesh = (try? mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh) ?? mesh
        }
        for sv: UInt32 in [1, 2] {
            let sIDs = faces.enumerated().compactMap { idx, f in
                (idx < faceSlots.count && faceSlots[idx] == sv) ? f.id : nil
            }
            if !sIDs.isEmpty {
                mesh = (try? mesh.setFaceAttributes(faceIDs: sIDs, materialSlot: sv).get().mesh) ?? mesh
            }
        }
        return mesh
    }

    // MARK: - 2. Rugged Coastal Basalt Sea-Cliff Island (Watertight)

    /// Generates a watertight jagged coastal cliff island with a flat lighthouse summit plateau at `Y = height` and base at `Y = 0`.
    public static func cliffIsland(
        id: MeshID = MeshID(),
        radius: Double = 6.5,
        height: Double = 3.2,
        plateauRadius: Double = 2.6,
        seed: Int = 421,
        segments: Int = 36
    ) throws -> MeshHandle {
        let rMax = max(1.0, radius)
        let h = max(0.5, height)
        let rTop = max(0.4, min(rMax * 0.78, plateauRadius))
        let n = max(12, min(64, segments))
        let tiers = 6

        func hashNoise(_ angle: Double, _ tier: Int) -> Double {
            let s = Double(seed) * 0.137
            let v1 = sin(angle * 3.0 + s + Double(tier) * 0.7) * 0.55
            let v2 = cos(angle * 5.0 - s * 1.7 + Double(tier) * 1.3) * 0.30
            let v3 = sin(angle * 9.0 + s * 2.3) * 0.15
            return v1 + v2 + v3
        }

        var positions: [SIMD3<Double>] = []
        var rings: [[UInt32]] = []
        let step = (2.0 * .pi) / Double(n)

        for t in 0...tiers {
            let u = Double(t) / Double(tiers) // 0 (seafloor base) -> 1 (flat summit plateau)
            let y = u * h
            let baseR = rMax + (rTop - rMax) * pow(u, 0.85)
            // Taper craggy noise smoothly toward 0 at the flat summit rim so structures sit cleanly
            let rockAmp = (1.0 - pow(u, 2.2)) * 0.24 * baseR
            var ring: [UInt32] = []
            ring.reserveCapacity(n)
            for i in 0..<n {
                let a = Double(i) * step
                let rPerturb = max(rTop * 0.65, baseR + hashNoise(a, t) * rockAmp)
                let yPerturb = (t == 0 || t == tiers) ? y : max(0.05, min(h - 0.05, y + hashNoise(a + 1.1, t) * 0.18))
                ring.append(UInt32(positions.count))
                positions.append(SIMD3<Double>(rPerturb * cos(a), yPerturb, -rPerturb * sin(a)))
            }
            rings.append(ring)
        }

        let botCenter = UInt32(positions.count); positions.append(SIMD3<Double>(0, 0, 0))
        let topCenter = UInt32(positions.count); positions.append(SIMD3<Double>(0, h, 0))

        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        let invR = 1.0 / (2.0 * rMax)

        func uvFor(_ idx: UInt32) -> SIMD2<Float> {
            let p = positions[Int(idx)]
            return SIMD2<Float>(Float(p.x * invR + 0.5), Float(p.z * invR + 0.5))
        }

        // Bottom base cap (-Y)
        for i in 0..<n {
            let next = (i + 1) % n
            faceCounts.append(3)
            let tri = [botCenter, rings[0][next], rings[0][i]]
            faceIndices.append(contentsOf: tri)
            cornerUVs.append(contentsOf: tri.map(uvFor))
        }

        // Craggy sea-cliff side quads
        for t in 0..<tiers {
            let lo = rings[t], hi = rings[t + 1]
            for i in 0..<n {
                let next = (i + 1) % n
                faceCounts.append(4)
                let q = [lo[i], lo[next], hi[next], hi[i]]
                faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: q.map(uvFor))
            }
        }

        // Flat lighthouse summit plateau cap (+Y)
        let topRing = rings[tiers]
        for i in 0..<n {
            let next = (i + 1) % n
            faceCounts.append(3)
            let tri = [topCenter, topRing[i], topRing[next]]
            faceIndices.append(contentsOf: tri)
            cornerUVs.append(contentsOf: tri.map(uvFor))
        }

        let built = try MeshHandle.buildFromRaw(
            id: id,
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        return (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
    }
}
