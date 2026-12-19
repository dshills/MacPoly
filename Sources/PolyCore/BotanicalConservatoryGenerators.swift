import Foundation
import simd
import PolyGeometry

// ============================================================================
// V3.9 Botanical & Architectural Courtyard Generators
// Watertight, manifold, multi-slot parametric courtyard assets resting on Y = 0
// ============================================================================

public enum BotanicalConservatoryGenerators {

    /// Generates a watertight, manifold 2-slot Classical Tiered Courtyard Fountain resting on Y = 0.
    /// - Slot 0: Carved stone/marble lower basin, molded rim, baluster stem, upper tiered bowls, and finial.
    /// - Slot 1: Still reflective water planes inside the lower pool and upper bowls + slender rising water spire.
    public static func tieredFountain(
        basinRadius: Double = 1.65,
        height: Double = 2.35,
        tiers: Int = 2,
        segments: Int = 36
    ) throws -> MeshHandle {
        let rBasin = max(0.65, min(basinRadius, 6.0))
        let totalH = max(0.9, min(height, 8.0))
        let tierCount = max(1, min(tiers, 3))
        let segs = max(12, min(segments, 64))

        var verts: [SIMD3<Double>] = []
        var uvs: [SIMD2<Double>] = []
        var faceVertexIDs: [[Int]] = []
        var faceUVs: [[SIMD2<Double>]] = []
        var faceSlots: [UInt32] = []

        func addRevolvedShell(profile: [(r: Double, y: Double)], slot: UInt32) {
            guard profile.count >= 2 else { return }
            let nProf = profile.count

            // Bottom center cap if first ring has r > 0
            let bottomCenterIdx = verts.count
            verts.append(SIMD3<Double>(0.0, profile[0].y, 0.0))
            uvs.append(SIMD2<Double>(0.5, 0.5))

            // Ring vertices
            let ringsStart = verts.count
            for (j, pt) in profile.enumerated() {
                let vCoord = Double(j) / Double(max(1, nProf - 1))
                for s in 0..<segs {
                    let theta = (Double(s) / Double(segs)) * 2.0 * Double.pi
                    let x = pt.r * cos(theta)
                    let z = pt.r * sin(theta)
                    verts.append(SIMD3<Double>(x, pt.y, z))
                    uvs.append(SIMD2<Double>(Double(s) / Double(segs), vCoord))
                }
            }

            // Top center cap
            let topCenterIdx = verts.count
            verts.append(SIMD3<Double>(0.0, profile[nProf - 1].y, 0.0))
            uvs.append(SIMD2<Double>(0.5, 0.5))

            // Bottom cap (outward normal -Y: looking from below, +X -> +Z is CW from above, so CCW from below is (bottom, s, sNext))
            for s in 0..<segs {
                let sNext = (s + 1) % segs
                let i0 = ringsStart + s
                let i1 = ringsStart + sNext
                faceVertexIDs.append([bottomCenterIdx, i0, i1])
                faceUVs.append([uvs[bottomCenterIdx], uvs[i0], uvs[i1]])
                faceSlots.append(slot)
            }

            // Side quads: outward normal for increasing y along positive r
            // At theta=0: p=(r,y,0). d/dtheta = (0,0,+r), d/dy = (0,+1,0).
            // (d/dtheta) x (d/dy) = (-r,0,0) -> inward! So (d/dy) x (d/dtheta) = (+r,0,0) -> outward!
            // Thus quad order: (j, s), (j+1, s), (j+1, sNext), (j, sNext) gives outward CCW!
            for j in 0..<(nProf - 1) {
                let r0 = ringsStart + j * segs
                let r1 = ringsStart + (j + 1) * segs
                for s in 0..<segs {
                    let sNext = (s + 1) % segs
                    let a = r0 + s
                    let b = r1 + s
                    let c = r1 + sNext
                    let d = r0 + sNext
                    faceVertexIDs.append([a, b, c, d])
                    faceUVs.append([uvs[a], uvs[b], uvs[c], uvs[d]])
                    faceSlots.append(slot)
                }
            }

            // Top cap (outward normal +Y: CCW from above is (top, sNext, s))
            let lastRing = ringsStart + (nProf - 1) * segs
            for s in 0..<segs {
                let sNext = (s + 1) % segs
                let i0 = lastRing + sNext
                let i1 = lastRing + s
                faceVertexIDs.append([topCenterIdx, i0, i1])
                faceUVs.append([uvs[topCenterIdx], uvs[i0], uvs[i1]])
                faceSlots.append(slot)
            }
        }

        // 1. Stone Outer Basin Rim & Floor (single watertight revolved solid)
        let rimH = totalH * 0.22
        let basinProfile: [(r: Double, y: Double)] = [
            (rBasin * 1.04, 0.0),
            (rBasin * 1.06, rimH * 0.14),
            (rBasin * 0.98, rimH * 0.26),
            (rBasin * 0.99, rimH * 0.78),
            (rBasin * 1.08, rimH * 0.90),
            (rBasin * 1.06, rimH),
            (rBasin * 0.90, rimH),
            (rBasin * 0.87, rimH * 0.88),
            (rBasin * 0.85, rimH * 0.20)
        ]
        addRevolvedShell(profile: basinProfile, slot: 0)

        // 2. Central Carved Baluster Pedestal + Tiered Scalloped Bowls + Finial (single watertight revolved solid)
        var columnProfile: [(r: Double, y: Double)] = [
            (rBasin * 0.30, rimH * 0.16),
            (rBasin * 0.28, rimH * 0.45),
            (rBasin * 0.18, rimH * 0.80),
            (rBasin * 0.22, rimH * 1.10)
        ]

        let stemStartY = rimH * 1.15
        let stemSpanY = totalH * 0.74 - stemStartY
        let tierStepY = stemSpanY / Double(tierCount)

        for t in 0..<tierCount {
            let frac = Double(t + 1) / Double(tierCount)
            let bowlY = stemStartY + Double(t + 1) * tierStepY
            let stemR = rBasin * (0.14 - 0.03 * frac)
            let bowlR = rBasin * (0.58 - 0.18 * Double(t))
            let bowlDepth = max(0.11, tierStepY * 0.30)

            columnProfile.append((stemR * 0.92, bowlY - bowlDepth * 1.35))
            columnProfile.append((stemR * 1.35, bowlY - bowlDepth * 0.95))
            columnProfile.append((bowlR * 0.78, bowlY - bowlDepth * 0.55))
            columnProfile.append((bowlR, bowlY - bowlDepth * 0.12))
            columnProfile.append((bowlR * 1.02, bowlY))
            columnProfile.append((bowlR * 0.92, bowlY))
            columnProfile.append((bowlR * 0.76, bowlY - bowlDepth * 0.26))
            columnProfile.append((stemR * 0.95, bowlY - bowlDepth * 0.30))
        }

        // Crowning Classical Finial Spire
        let finialBaseY = stemStartY + stemSpanY
        columnProfile.append((rBasin * 0.11, finialBaseY + totalH * 0.04))
        columnProfile.append((rBasin * 0.06, finialBaseY + totalH * 0.09))
        columnProfile.append((rBasin * 0.09, finialBaseY + totalH * 0.15))
        columnProfile.append((rBasin * 0.04, finialBaseY + totalH * 0.21))
        columnProfile.append((rBasin * 0.012, totalH))

        addRevolvedShell(profile: columnProfile, slot: 0)

        // 3. Slot 1: Shimmering Water Pool in Lower Basin (thin watertight water disk)
        let poolWaterY = rimH * 0.80
        let poolWaterProfile: [(r: Double, y: Double)] = [
            (rBasin * 0.855, poolWaterY - 0.025),
            (rBasin * 0.865, poolWaterY)
        ]
        addRevolvedShell(profile: poolWaterProfile, slot: 1)

        // 4. Slot 1: Water Surfaces inside Upper Tiered Bowls
        for t in 0..<tierCount {
            let bowlY = stemStartY + Double(t + 1) * tierStepY
            let bowlR = rBasin * (0.58 - 0.18 * Double(t))
            let wY = bowlY - 0.035
            let bowlWaterProfile: [(r: Double, y: Double)] = [
                (bowlR * 0.86, wY - 0.02),
                (bowlR * 0.88, wY)
            ]
            addRevolvedShell(profile: bowlWaterProfile, slot: 1)
        }

        // 5. Slot 1: Graceful Rising Fountain Water Plume above Finial
        let plumeH = totalH * 0.16
        let plumeProfile: [(r: Double, y: Double)] = [
            (rBasin * 0.022, totalH - 0.02),
            (rBasin * 0.036, totalH + plumeH * 0.55),
            (rBasin * 0.052, totalH + plumeH * 0.88),
            (rBasin * 0.014, totalH + plumeH)
        ]
        addRevolvedShell(profile: plumeProfile, slot: 1)

        return try buildValidatedMesh(
            verts: verts,
            faceVertexIDs: faceVertexIDs,
            faceUVs: faceUVs,
            faceSlots: faceSlots
        )
    }

    /// Generates a watertight, manifold 2-slot Neoclassical Fluted Botanical Planter Urn resting on Y = 0.
    /// - Slot 0: Sculpted urn body, rolled lip rim, waist collar, and stepped circular plinth foot.
    /// - Slot 1: Rich curved potting soil mound nestled inside the urn rim.
    public static func ornatePlanter(
        radius: Double = 0.52,
        height: Double = 0.78,
        segments: Int = 32
    ) throws -> MeshHandle {
        let rMax = max(0.18, min(radius, 3.0))
        let h = max(0.22, min(height, 4.0))
        let segs = max(12, min(segments, 64))

        var verts: [SIMD3<Double>] = []
        var uvs: [SIMD2<Double>] = []
        var faceVertexIDs: [[Int]] = []
        var faceUVs: [[SIMD2<Double>]] = []
        var faceSlots: [UInt32] = []

        func addRevolvedShell(profile: [(r: Double, y: Double)], slot: UInt32) {
            let nProf = profile.count
            let bottomCenterIdx = verts.count
            verts.append(SIMD3<Double>(0.0, profile[0].y, 0.0))
            uvs.append(SIMD2<Double>(0.5, 0.5))

            let ringsStart = verts.count
            for (j, pt) in profile.enumerated() {
                let vCoord = Double(j) / Double(max(1, nProf - 1))
                for s in 0..<segs {
                    let theta = (Double(s) / Double(segs)) * 2.0 * Double.pi
                    verts.append(SIMD3<Double>(pt.r * cos(theta), pt.y, pt.r * sin(theta)))
                    uvs.append(SIMD2<Double>(Double(s) / Double(segs), vCoord))
                }
            }

            let topCenterIdx = verts.count
            verts.append(SIMD3<Double>(0.0, profile[nProf - 1].y, 0.0))
            uvs.append(SIMD2<Double>(0.5, 0.5))

            for s in 0..<segs {
                let sNext = (s + 1) % segs
                let i0 = ringsStart + s
                let i1 = ringsStart + sNext
                faceVertexIDs.append([bottomCenterIdx, i0, i1])
                faceUVs.append([uvs[bottomCenterIdx], uvs[i0], uvs[i1]])
                faceSlots.append(slot)
            }

            for j in 0..<(nProf - 1) {
                let r0 = ringsStart + j * segs
                let r1 = ringsStart + (j + 1) * segs
                for s in 0..<segs {
                    let sNext = (s + 1) % segs
                    let a = r0 + s
                    let b = r1 + s
                    let c = r1 + sNext
                    let d = r0 + sNext
                    faceVertexIDs.append([a, b, c, d])
                    faceUVs.append([uvs[a], uvs[b], uvs[c], uvs[d]])
                    faceSlots.append(slot)
                }
            }

            let lastRing = ringsStart + (nProf - 1) * segs
            for s in 0..<segs {
                let sNext = (s + 1) % segs
                let i0 = lastRing + sNext
                let i1 = lastRing + s
                faceVertexIDs.append([topCenterIdx, i0, i1])
                faceUVs.append([uvs[topCenterIdx], uvs[i0], uvs[i1]])
                faceSlots.append(slot)
            }
        }

        // Slot 0: Neoclassical Urn Vessel
        let urnProfile: [(r: Double, y: Double)] = [
            (rMax * 0.68, 0.0),
            (rMax * 0.70, h * 0.07),
            (rMax * 0.54, h * 0.13),
            (rMax * 0.42, h * 0.22),
            (rMax * 0.46, h * 0.28),
            (rMax * 0.76, h * 0.44),
            (rMax * 0.90, h * 0.68),
            (rMax * 0.94, h * 0.84),
            (rMax * 1.06, h * 0.92),
            (rMax * 1.04, h),
            (rMax * 0.88, h),
            (rMax * 0.84, h * 0.88),
            (rMax * 0.80, h * 0.72)
        ]
        addRevolvedShell(profile: urnProfile, slot: 0)

        // Slot 1: Potting Soil Mound
        let soilProfile: [(r: Double, y: Double)] = [
            (rMax * 0.81, h * 0.74),
            (rMax * 0.83, h * 0.86),
            (rMax * 0.52, h * 0.93),
            (rMax * 0.18, h * 0.96)
        ]
        addRevolvedShell(profile: soilProfile, slot: 1)

        return try buildValidatedMesh(
            verts: verts,
            faceVertexIDs: faceVertexIDs,
            faceUVs: faceUVs,
            faceSlots: faceSlots
        )
    }

    // MARK: - Shared Mesh Builder Helper

    private static func buildValidatedMesh(
        verts: [SIMD3<Double>],
        faceVertexIDs: [[Int]],
        faceUVs: [[SIMD2<Double>]],
        faceSlots: [UInt32]
    ) throws -> MeshHandle {
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        faceCounts.reserveCapacity(faceVertexIDs.count)

        for fIdx in 0..<faceVertexIDs.count {
            let vList = faceVertexIDs[fIdx]
            let uvList = faceUVs[fIdx]
            faceCounts.append(UInt32(vList.count))
            for k in 0..<vList.count {
                faceIndices.append(UInt32(vList[k]))
                let uv = uvList[k]
                cornerUVs.append(SIMD2<Float>(Float(uv.x), Float(uv.y)))
            }
        }

        let built = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: verts,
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
}
