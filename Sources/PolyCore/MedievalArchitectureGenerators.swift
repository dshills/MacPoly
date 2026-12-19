import Foundation
import simd
import PolyGeometry

// ============================================================================
// V4.3 Medieval Fortress & Highland Castle Architectural Generators
// Watertight, manifold, multi-slot parametric castle keep & battlement assets
// ============================================================================

public enum MedievalArchitectureGenerators {

    /// Generates a watertight, manifold 2-slot Medieval Cylindrical Castle Keep / Turret Tower resting on Y = 0.
    /// - Slot 0: Battered stone masonry cylinder, corbeled machicolation parapet collar, and crenelated merlon battlements.
    /// - Slot 1: Steep conical slate spire roof & crowning wrought-iron finial (optional `hasSpireRoof: true`).
    public static func castleTower(
        radius: Double = 2.1,
        height: Double = 8.4,
        merlons: Int = 10,
        hasSpireRoof: Bool = true,
        segments: Int = 28
    ) throws -> MeshHandle {
        let r = max(0.75, min(radius, 8.0))
        let h = max(2.2, min(height, 26.0))
        let nMerlons = max(6, min(merlons, 20))
        let segs = max(14, min(segments, 48))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        func addRevolvedShell(profile: [(r: Double, y: Double)], slot: UInt32, smooth: Bool) {
            let nP = profile.count
            let botIdx = UInt32(positions.count); positions.append(SIMD3(0.0, profile[0].y, 0.0))
            let rStart = UInt32(positions.count)
            for pt in profile {
                for s in 0..<segs {
                    let a = (Double(s) / Double(segs)) * 2.0 * .pi
                    positions.append(SIMD3(pt.r * cos(a), pt.y, pt.r * sin(a)))
                }
            }
            let topIdx = UInt32(positions.count); positions.append(SIMD3(0.0, profile[nP - 1].y, 0.0))

            for s in 0..<segs {
                let sn = (s + 1) % segs
                faceCounts.append(3)
                faceIndices.append(contentsOf: [botIdx, rStart + UInt32(s), rStart + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(0, 0), SIMD2(1, 0)])
                faceSlots.append(slot)
                faceSmooth.append(false)
            }
            for j in 0..<(nP - 1) {
                let r0 = rStart + UInt32(j * segs)
                let r1 = rStart + UInt32((j + 1) * segs)
                let v0 = Float(j) / Float(max(1, nP - 1))
                let v1 = Float(j + 1) / Float(max(1, nP - 1))
                for s in 0..<segs {
                    let sn = (s + 1) % segs
                    let u0 = Float(s) / Float(segs)
                    let u1 = Float(s + 1) / Float(segs)
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [r0 + UInt32(s), r1 + UInt32(s), r1 + UInt32(sn), r0 + UInt32(sn)])
                    cornerUVs.append(contentsOf: [SIMD2(u0, v0), SIMD2(u0, v1), SIMD2(u1, v1), SIMD2(u1, v0)])
                    faceSlots.append(slot)
                    faceSmooth.append(smooth)
                }
            }
            let lastR = rStart + UInt32((nP - 1) * segs)
            for s in 0..<segs {
                let sn = (s + 1) % segs
                faceCounts.append(3)
                faceIndices.append(contentsOf: [topIdx, lastR + UInt32(sn), lastR + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(1, 1), SIMD2(0, 1)])
                faceSlots.append(slot)
                faceSmooth.append(false)
            }
        }

        func appendRotatedBox(center: SIMD3<Double>, size: SIMD3<Double>, yawY: Double, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let cY = cos(yawY), sY = sin(yawY)
            let local: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
            let base = UInt32(positions.count)
            for p in local {
                let rx = p.x * cY + p.z * sY
                let rz = -p.x * sY + p.z * cY
                positions.append(center + SIMD3(rx, p.y, rz))
            }
            let quads: [[UInt32]] = [
                [base+0, base+3, base+2, base+1],
                [base+4, base+5, base+6, base+7],
                [base+0, base+1, base+5, base+4],
                [base+3, base+7, base+6, base+2],
                [base+0, base+4, base+7, base+3],
                [base+1, base+2, base+6, base+5]
            ]
            let uvs: [SIMD2<Float>] = [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)]
            for q in quads {
                faceCounts.append(4)
                faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: uvs)
                faceSlots.append(slot)
                faceSmooth.append(false)
            }
        }

        // 1. Slot 0: Battered Cylindrical Stone Keep + Corbeled Parapet Collar
        let parapetY = h * 0.88
        let collarR = r * 1.12
        let towerProfile: [(r: Double, y: Double)] = [
            (r * 1.16, 0.0),
            (r * 1.12, h * 0.08),
            (r * 1.00, h * 0.22),
            (r * 0.96, h * 0.76),
            (r * 1.02, h * 0.81),
            (collarR,  h * 0.85),
            (collarR,  parapetY),
            (r * 0.86, parapetY)
        ]
        addRevolvedShell(profile: towerProfile, slot: 0, smooth: true)

        // 2. Slot 0: Crenelated Stone Merlon Battlements ringing the parapet crown!
        let merlonH = max(0.45, h * 0.12)
        let merlonDepth = max(0.24, r * 0.18)
        let merlonArcW = (2.0 * .pi * collarR) / Double(nMerlons) * 0.56
        let ringR = collarR - merlonDepth * 0.52
        for m in 0..<nMerlons {
            let a = (Double(m) / Double(nMerlons)) * 2.0 * .pi
            let cx = ringR * cos(a)
            let cz = ringR * sin(a)
            appendRotatedBox(
                center: SIMD3(cx, parapetY + merlonH * 0.46, cz),
                size: SIMD3(merlonDepth, merlonH, merlonArcW),
                yawY: -a,
                slot: 0
            )
        }

        // 3. Slot 1: Steep Conical Slate Turret Roof + Crowning Spire Finial
        if hasSpireRoof {
            let roofBaseY = parapetY + merlonH * 0.18
            let roofH = h * 0.48
            let roofR = r * 1.04
            let roofProfile: [(r: Double, y: Double)] = [
                (roofR * 0.92, roofBaseY - 0.08),
                (roofR * 1.06, roofBaseY + 0.08),
                (roofR * 0.68, roofBaseY + roofH * 0.38),
                (roofR * 0.34, roofBaseY + roofH * 0.72),
                (roofR * 0.08, roofBaseY + roofH * 0.94),
                (0.025,        roofBaseY + roofH),
                (0.020,        roofBaseY + roofH + 0.55)
            ]
            addRevolvedShell(profile: roofProfile, slot: 1, smooth: true)
        }

        let built = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        var mesh = (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        let faceIDs = mesh.faces.map(\.id)
        let smoothIDs = faceIDs.enumerated().compactMap { idx, fid in
            (idx < faceSmooth.count && faceSmooth[idx]) ? fid : nil
        }
        if !smoothIDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh
        }
        let slot1IDs = faceIDs.enumerated().compactMap { idx, fid in
            (idx < faceSlots.count && faceSlots[idx] == 1) ? fid : nil
        }
        if !slot1IDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: slot1IDs, materialSlot: 1).get().mesh
        }
        return mesh
    }

    /// Generates a watertight, manifold Crenelated Stone Castle Curtain Wall Segment resting on Y = 0 aligned along X.
    public static func battlementWall(
        length: Double = 7.5,
        height: Double = 4.6,
        thickness: Double = 1.15,
        merlons: Int = 6
    ) throws -> MeshHandle {
        let L = max(2.0, min(length, 24.0))
        let H = max(1.6, min(height, 14.0))
        let T = max(0.45, min(thickness, 4.0))
        let nM = max(2, min(merlons, 18))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []

        func appendBox(center: SIMD3<Double>, size: SIMD3<Double>) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let local: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
            let base = UInt32(positions.count)
            for p in local { positions.append(center + p) }
            let quads: [[UInt32]] = [
                [base+0, base+3, base+2, base+1],
                [base+4, base+5, base+6, base+7],
                [base+0, base+1, base+5, base+4],
                [base+3, base+7, base+6, base+2],
                [base+0, base+4, base+7, base+3],
                [base+1, base+2, base+6, base+5]
            ]
            let uvs: [SIMD2<Float>] = [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)]
            for q in quads {
                faceCounts.append(4)
                faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: uvs)
            }
        }

        // Battered foundation plinth + main curtain wall body + overhanging corbel cornice
        let baseH = H * 0.16
        let wallH = H * 0.72
        let parapetY = baseH + wallH
        appendBox(center: SIMD3(0, baseH * 0.5, 0), size: SIMD3(L, baseH, T * 1.24))
        appendBox(center: SIMD3(0, baseH + wallH * 0.5, 0), size: SIMD3(L, wallH, T))
        appendBox(center: SIMD3(0, parapetY - 0.14, 0), size: SIMD3(L, 0.28, T * 1.16))

        // Front (+Z) and rear (-Z) crenelated merlons along the wallwalk
        let merlonH = max(0.45, H * 0.18)
        let stepX = L / Double(nM)
        let merlonW = stepX * 0.54
        let merlonZ = T * 0.28
        for i in 0..<nM {
            let x = -L * 0.5 + stepX * (Double(i) + 0.5)
            appendBox(center: SIMD3(x, parapetY + merlonH * 0.45,  T * 0.44), size: SIMD3(merlonW, merlonH, merlonZ))
            appendBox(center: SIMD3(x, parapetY + merlonH * 0.45, -T * 0.44), size: SIMD3(merlonW, merlonH, merlonZ))
        }

        let built = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        return (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
    }
}
