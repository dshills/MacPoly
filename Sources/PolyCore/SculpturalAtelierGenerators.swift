import Foundation
import simd
import PolyGeometry

// ============================================================================
// V4.1 Sculptural Tea Ceremony & Subsurface-Scattering Showcase Generators
// Watertight, manifold, multi-slot parametric ceramic & beeswax assets
// ============================================================================

public enum SculpturalAtelierGenerators {

    /// Generates a watertight, manifold 2-slot Artisanal Ceramic / Jade Teapot resting on Y = 0.
    /// - Slot 0: Sculpted bulbous vessel body, recessed foot ring, S-curved tapering spout, and arched ergonomic handle.
    /// - Slot 1: Recessed domed lid + turned pearl finial knob.
    public static func ceramicTeapot(
        bodyRadius: Double = 0.52,
        height: Double = 0.72,
        segments: Int = 36
    ) throws -> MeshHandle {
        let r = max(0.18, min(bodyRadius, 2.5))
        let h = max(0.24, min(height, 3.5))
        let segs = max(14, min(segments, 64))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []

        func addRevolvedShell(profile: [(r: Double, y: Double)], slot: UInt32) {
            let nProf = profile.count
            let botIdx = UInt32(positions.count)
            positions.append(SIMD3<Double>(0.0, profile[0].y, 0.0))

            let ringsStart = UInt32(positions.count)
            for pt in profile {
                for s in 0..<segs {
                    let a = (Double(s) / Double(segs)) * 2.0 * .pi
                    positions.append(SIMD3<Double>(pt.r * cos(a), pt.y, pt.r * sin(a)))
                }
            }

            let topIdx = UInt32(positions.count)
            positions.append(SIMD3<Double>(0.0, profile[nProf - 1].y, 0.0))

            // Bottom cap (-Y)
            for s in 0..<segs {
                let sn = (s + 1) % segs
                faceCounts.append(3)
                faceIndices.append(contentsOf: [botIdx, ringsStart + UInt32(s), ringsStart + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(0, 0), SIMD2(1, 0)])
                faceSlots.append(slot)
            }
            // Side quads
            for j in 0..<(nProf - 1) {
                let r0 = ringsStart + UInt32(j * segs)
                let r1 = ringsStart + UInt32((j + 1) * segs)
                let v0 = Float(j) / Float(max(1, nProf - 1))
                let v1 = Float(j + 1) / Float(max(1, nProf - 1))
                for s in 0..<segs {
                    let sn = (s + 1) % segs
                    let u0 = Float(s) / Float(segs)
                    let u1 = Float(s + 1) / Float(segs)
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [r0 + UInt32(s), r1 + UInt32(s), r1 + UInt32(sn), r0 + UInt32(sn)])
                    cornerUVs.append(contentsOf: [SIMD2(u0, v0), SIMD2(u0, v1), SIMD2(u1, v1), SIMD2(u1, v0)])
                    faceSlots.append(slot)
                }
            }
            // Top cap (+Y)
            let lastRing = ringsStart + UInt32((nProf - 1) * segs)
            for s in 0..<segs {
                let sn = (s + 1) % segs
                faceCounts.append(3)
                faceIndices.append(contentsOf: [topIdx, lastRing + UInt32(sn), lastRing + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(1, 1), SIMD2(0, 1)])
                faceSlots.append(slot)
            }
        }

        func addSweptTube(
            spine: [(p: SIMD3<Double>, r: Double)],
            tubeSegs: Int,
            slot: UInt32
        ) {
            guard spine.count >= 2 else { return }
            let m = spine.count
            let ts = max(8, tubeSegs)
            var tangents: [SIMD3<Double>] = []
            for i in 0..<m {
                let prev = spine[max(0, i - 1)].p
                let next = spine[min(m - 1, i + 1)].p
                tangents.append(simd_normalize(next - prev))
            }

            // Parallel-transport frame along the XY-plane spline (Z is perpendicular to curve plane!)
            let zAxis = SIMD3<Double>(0, 0, 1)
            let ringsStart = UInt32(positions.count)
            for i in 0..<m {
                let T = tangents[i]
                let N = simd_normalize(simd_cross(zAxis, T))
                let B = zAxis
                let center = spine[i].p
                let rad = spine[i].r
                for s in 0..<ts {
                    let a = (Double(s) / Double(ts)) * 2.0 * .pi
                    let pt = center + (N * cos(a) + B * sin(a)) * rad
                    positions.append(pt)
                }
            }
            let startCap = UInt32(positions.count); positions.append(spine[0].p)
            let endCap = UInt32(positions.count); positions.append(spine[m - 1].p)

            for i in 0..<(m - 1) {
                let r0 = ringsStart + UInt32(i * ts)
                let r1 = ringsStart + UInt32((i + 1) * ts)
                let v0 = Float(i) / Float(m - 1)
                let v1 = Float(i + 1) / Float(m - 1)
                for s in 0..<ts {
                    let sn = (s + 1) % ts
                    let u0 = Float(s) / Float(ts)
                    let u1 = Float(s + 1) / Float(ts)
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [r0 + UInt32(s), r0 + UInt32(sn), r1 + UInt32(sn), r1 + UInt32(s)])
                    cornerUVs.append(contentsOf: [SIMD2(u0, v0), SIMD2(u1, v0), SIMD2(u1, v1), SIMD2(u0, v1)])
                    faceSlots.append(slot)
                }
            }
            // Start cap
            for s in 0..<ts {
                let sn = (s + 1) % ts
                faceCounts.append(3)
                faceIndices.append(contentsOf: [startCap, ringsStart + UInt32(sn), ringsStart + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(1, 0), SIMD2(0, 0)])
                faceSlots.append(slot)
            }
            // End cap
            let lastR = ringsStart + UInt32((m - 1) * ts)
            for s in 0..<ts {
                let sn = (s + 1) % ts
                faceCounts.append(3)
                faceIndices.append(contentsOf: [endCap, lastR + UInt32(s), lastR + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(0, 1), SIMD2(1, 1)])
                faceSlots.append(slot)
            }
        }

        // 1. Bulbous Artisanal Teapot Body (Slot 0)
        let bodyProfile: [(r: Double, y: Double)] = [
            (r * 0.54, 0.0),
            (r * 0.57, h * 0.05),
            (r * 0.52, h * 0.10),
            (r * 0.78, h * 0.22),
            (r * 0.96, h * 0.38),
            (r * 1.00, h * 0.52),
            (r * 0.92, h * 0.66),
            (r * 0.74, h * 0.77),
            (r * 0.54, h * 0.83),
            (r * 0.57, h * 0.88),
            (r * 0.51, h * 0.88)
        ]
        addRevolvedShell(profile: bodyProfile, slot: 0)

        // 2. Domed Lid & Turned Pearl Finial Knob (Slot 1)
        let lidProfile: [(r: Double, y: Double)] = [
            (r * 0.50, h * 0.84),
            (r * 0.53, h * 0.88),
            (r * 0.42, h * 0.93),
            (r * 0.20, h * 0.96),
            (r * 0.08, h * 0.98),
            (r * 0.14, h * 1.03),
            (r * 0.15, h * 1.07),
            (r * 0.09, h * 1.11),
            (r * 0.02, h * 1.13)
        ]
        addRevolvedShell(profile: lidProfile, slot: 1)

        // 3. Sweeping S-Curved Spout (+X side, Slot 0)
        var spoutSpine: [(p: SIMD3<Double>, r: Double)] = []
        let spoutSteps = 14
        let p0 = SIMD3<Double>(r * 0.72, h * 0.34, 0.0)
        let p1 = SIMD3<Double>(r * 1.28, h * 0.30, 0.0)
        let p2 = SIMD3<Double>(r * 1.32, h * 0.82, 0.0)
        let p3 = SIMD3<Double>(r * 1.66, h * 0.87, 0.0)
        for i in 0...spoutSteps {
            let t = Double(i) / Double(spoutSteps)
            let mt = 1.0 - t
            let pos = (mt * mt * mt) * p0 + 3.0 * (mt * mt) * t * p1 + 3.0 * mt * (t * t) * p2 + (t * t * t) * p3
            let rad = r * (0.20 * (1.0 - t) + 0.072 * t)
            spoutSpine.append((pos, rad))
        }
        addSweptTube(spine: spoutSpine, tubeSegs: 16, slot: 0)

        // 4. Sculpted Arched Ergonomic Handle (-X side, Slot 0)
        var handleSpine: [(p: SIMD3<Double>, r: Double)] = []
        let handleSteps = 16
        let h0 = SIMD3<Double>(-r * 0.70, h * 0.76, 0.0)
        let h1 = SIMD3<Double>(-r * 1.62, h * 0.82, 0.0)
        let h2 = SIMD3<Double>(-r * 1.56, h * 0.24, 0.0)
        let h3 = SIMD3<Double>(-r * 0.78, h * 0.28, 0.0)
        for i in 0...handleSteps {
            let t = Double(i) / Double(handleSteps)
            let mt = 1.0 - t
            let pos = (mt * mt * mt) * h0 + 3.0 * (mt * mt) * t * h1 + 3.0 * mt * (t * t) * h2 + (t * t * t) * h3
            let rad = r * (0.088 + 0.018 * sin(t * .pi))
            handleSpine.append((pos, rad))
        }
        addSweptTube(spine: handleSpine, tubeSegs: 14, slot: 0)

        let built = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        var mesh = (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        let faces = mesh.faces
        let allIDs = faces.map(\.id)
        if !allIDs.isEmpty {
            mesh = (try? mesh.setFaceAttributes(faceIDs: allIDs, smooth: true).get().mesh) ?? mesh
        }
        let slot1IDs = faces.enumerated().compactMap { idx, f in
            (idx < faceSlots.count && faceSlots[idx] == 1) ? f.id : nil
        }
        if !slot1IDs.isEmpty {
            mesh = (try? mesh.setFaceAttributes(faceIDs: slot1IDs, materialSlot: 1).get().mesh) ?? mesh
        }
        return mesh
    }

    /// Generates a watertight, manifold 3-slot Sculpted Melted-Top Beeswax Pillar Candle resting on Y = 0.
    /// - Slot 0: Organic cupped beeswax pillar body (engineered to showcase V4.1 Subsurface Scattering!).
    /// - Slot 1: Dark braided cotton wick.
    /// - Slot 2: Teardrop glowing emissive candle flame.
    public static func pillarCandle(
        radius: Double = 0.16,
        height: Double = 0.52,
        segments: Int = 28
    ) throws -> MeshHandle {
        let r = max(0.05, min(radius, 1.5))
        let h = max(0.10, min(height, 3.0))
        let segs = max(12, min(segments, 48))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []

        func addRevolvedShell(profile: [(r: Double, y: Double)], organicRimWave: Double, slot: UInt32) {
            let nProf = profile.count
            let botIdx = UInt32(positions.count)
            positions.append(SIMD3<Double>(0.0, profile[0].y, 0.0))

            let ringsStart = UInt32(positions.count)
            for (j, pt) in profile.enumerated() {
                let rimWeight = (organicRimWave > 0.0 && j >= nProf - 4 && j <= nProf - 2) ? 1.0 : 0.0
                for s in 0..<segs {
                    let a = (Double(s) / Double(segs)) * 2.0 * .pi
                    let wave = rimWeight * organicRimWave * (0.55 * sin(a * 2.0 + 0.6) + 0.45 * cos(a * 3.0 - 0.4))
                    positions.append(SIMD3<Double>(pt.r * cos(a), pt.y + wave, pt.r * sin(a)))
                }
            }

            let topIdx = UInt32(positions.count)
            positions.append(SIMD3<Double>(0.0, profile[nProf - 1].y, 0.0))

            for s in 0..<segs {
                let sn = (s + 1) % segs
                faceCounts.append(3)
                faceIndices.append(contentsOf: [botIdx, ringsStart + UInt32(s), ringsStart + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(0, 0), SIMD2(1, 0)])
                faceSlots.append(slot)
            }
            for j in 0..<(nProf - 1) {
                let r0 = ringsStart + UInt32(j * segs)
                let r1 = ringsStart + UInt32((j + 1) * segs)
                let v0 = Float(j) / Float(max(1, nProf - 1))
                let v1 = Float(j + 1) / Float(max(1, nProf - 1))
                for s in 0..<segs {
                    let sn = (s + 1) % segs
                    let u0 = Float(s) / Float(segs)
                    let u1 = Float(s + 1) / Float(segs)
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [r0 + UInt32(s), r1 + UInt32(s), r1 + UInt32(sn), r0 + UInt32(sn)])
                    cornerUVs.append(contentsOf: [SIMD2(u0, v0), SIMD2(u0, v1), SIMD2(u1, v1), SIMD2(u1, v0)])
                    faceSlots.append(slot)
                }
            }
            let lastRing = ringsStart + UInt32((nProf - 1) * segs)
            for s in 0..<segs {
                let sn = (s + 1) % segs
                faceCounts.append(3)
                faceIndices.append(contentsOf: [topIdx, lastRing + UInt32(sn), lastRing + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(1, 1), SIMD2(0, 1)])
                faceSlots.append(slot)
            }
        }

        // 1. Sculpted Melted-Cup Beeswax Pillar (Slot 0)
        let cupDepth = min(h * 0.14, r * 0.35)
        let waxProfile: [(r: Double, y: Double)] = [
            (r * 0.98, 0.0),
            (r * 1.00, h * 0.04),
            (r * 1.01, h * 0.52),
            (r * 0.99, h * 0.88),
            (r * 1.02, h * 0.97),
            (r * 0.94, h),
            (r * 0.80, h - cupDepth * 0.45),
            (r * 0.45, h - cupDepth)
        ]
        addRevolvedShell(profile: waxProfile, organicRimWave: min(0.025, h * 0.045), slot: 0)

        // 2. Braided Dark Wick (Slot 1)
        let wickBaseY = h - cupDepth - 0.01
        let wickH = min(0.065, max(0.028, r * 0.32))
        let wickR = max(0.004, r * 0.055)
        let wickProfile: [(r: Double, y: Double)] = [
            (wickR, wickBaseY),
            (wickR * 0.85, wickBaseY + wickH)
        ]
        addRevolvedShell(profile: wickProfile, organicRimWave: 0.0, slot: 1)

        // 3. Glowing Teardrop Candle Flame (Slot 2)
        let flameBaseY = wickBaseY + wickH * 0.72
        let flameH = max(0.075, min(0.22, r * 0.95))
        let flameR = max(0.018, r * 0.24)
        let flameProfile: [(r: Double, y: Double)] = [
            (flameR * 0.28, flameBaseY),
            (flameR * 0.92, flameBaseY + flameH * 0.24),
            (flameR * 1.00, flameBaseY + flameH * 0.42),
            (flameR * 0.68, flameBaseY + flameH * 0.68),
            (flameR * 0.25, flameBaseY + flameH * 0.88),
            (flameR * 0.04, flameBaseY + flameH)
        ]
        addRevolvedShell(profile: flameProfile, organicRimWave: 0.0, slot: 2)

        let built = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        var mesh = (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        let faces = mesh.faces
        let allIDs = faces.map(\.id)
        if !allIDs.isEmpty {
            mesh = (try? mesh.setFaceAttributes(faceIDs: allIDs, smooth: true).get().mesh) ?? mesh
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
}
