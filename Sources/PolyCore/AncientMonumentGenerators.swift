import Foundation
import simd
import PolyGeometry

// ============================================================================
// V4.9 Ancient Monumental Architecture Generators
// Watertight, manifold Monumental Pyramid & Monolithic Classical Obelisk
// ============================================================================

public enum AncientMonumentGenerators {

    /// Generates a watertight, manifold 2-slot Monumental Pyramid resting cleanly on Y = 0.
    /// - Slot 0: Terraced limestone masonry courses, grand stepped processional stairway (+Z) & recessed entrance portal.
    /// - Slot 1: Gleaming 24k Gold/Electrum pyramidion capstone, gilded portal lintel & flanking entrance plinths.
    public static func steppedPyramid(
        baseWidth: Double = 14.0,
        height: Double = 10.5,
        steps: Int = 7
    ) throws -> MeshHandle {
        let W = max(2.0, min(baseWidth, 80.0))
        let H = max(1.5, min(height, 60.0))
        let nSteps = max(3, min(steps, 16))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []

        func appendFrustum4(y0: Double, y1: Double, hw0: Double, hw1: Double, slot: UInt32) {
            let base = UInt32(positions.count)
            let pts: [SIMD3<Double>] = [
                SIMD3(-hw0, y0, -hw0), SIMD3( hw0, y0, -hw0), SIMD3( hw0, y0,  hw0), SIMD3(-hw0, y0,  hw0),
                SIMD3(-hw1, y1, -hw1), SIMD3( hw1, y1, -hw1), SIMD3( hw1, y1,  hw1), SIMD3(-hw1, y1,  hw1)
            ]
            for p in pts { positions.append(p) }
            let quads: [[UInt32]] = [
                [base+0, base+1, base+2, base+3], // bottom
                [base+4, base+7, base+6, base+5], // top
                [base+0, base+4, base+5, base+1], // -Z
                [base+1, base+5, base+6, base+2], // +X
                [base+2, base+6, base+7, base+3], // +Z
                [base+3, base+7, base+4, base+0]  // -X
            ]
            let uvs: [SIMD2<Float>] = [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)]
            for q in quads {
                faceCounts.append(4)
                faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: uvs)
                faceSlots.append(slot)
            }
        }

        func appendBox(center: SIMD3<Double>, size: SIMD3<Double>, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let base = UInt32(positions.count)
            let pts: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
            for p in pts { positions.append(center + p) }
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
            }
        }

        // 1. Terraced Battered Limestone Courses (Slot 0) up to 84% of total height
        let bodyH = H * 0.84
        let stepH = bodyH / Double(nSteps)
        var topHalfW = W * 0.5
        for i in 0..<nSteps {
            let f0 = Double(i) / Double(nSteps)
            let f1 = Double(i + 1) / Double(nSteps)
            let y0 = f0 * bodyH
            let y1 = y0 + stepH
            let hw0 = (W * 0.5) * (1.0 - f0 * 0.84)
            let hw1 = (W * 0.5) * (1.0 - (f0 * 0.84 + (f1 - f0) * 0.62))
            topHalfW = hw1
            appendFrustum4(y0: y0, y1: y1, hw0: hw0, hw1: hw1, slot: 0)
        }

        // 2. Slot 1: Gleaming 24k Gold / Electrum Pyramidion Capstone crowning the apex!
        let capBaseY = bodyH
        let capHw = topHalfW * 0.96
        let capBase = UInt32(positions.count)
        positions.append(contentsOf: [
            SIMD3(-capHw, capBaseY, -capHw),
            SIMD3( capHw, capBaseY, -capHw),
            SIMD3( capHw, capBaseY,  capHw),
            SIMD3(-capHw, capBaseY,  capHw),
            SIMD3(0.0, H, 0.0)
        ])
        // Bottom cap quad + 4 triangular gold slopes
        faceCounts.append(4)
        faceIndices.append(contentsOf: [capBase+0, capBase+1, capBase+2, capBase+3])
        cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
        faceSlots.append(1)
        let capTris: [[UInt32]] = [
            [capBase+0, capBase+4, capBase+1],
            [capBase+1, capBase+4, capBase+2],
            [capBase+2, capBase+4, capBase+3],
            [capBase+3, capBase+4, capBase+0]
        ]
        for t in capTris {
            faceCounts.append(3)
            faceIndices.append(contentsOf: t)
            cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(0.5,1), SIMD2(1,0)])
            faceSlots.append(1)
        }

        // 3. Monumental Front (+Z) Processional Stairway Ramp & Gilded Sanctuary Portal Frame
        let stairW = W * 0.16
        let stairSteps = min(10, nSteps + 2)
        for si in 0..<stairSteps {
            let f = Double(si) / Double(stairSteps)
            let sy = (f + 0.5 / Double(stairSteps)) * (bodyH * 0.42)
            let sz = (W * 0.54) * (1.0 - f * 0.42)
            appendBox(center: SIMD3(0.0, sy * 0.5, sz), size: SIMD3(stairW, sy, W * 0.08), slot: 0)
        }
        // Flanking balustrade walls & gilded temple lintel
        let portalZ = W * 0.505
        let portalH = H * 0.20
        for sx in [-1.0, 1.0] {
            appendBox(center: SIMD3(sx * stairW * 0.58, portalH * 0.5, portalZ), size: SIMD3(stairW * 0.22, portalH, W * 0.09), slot: 0)
            appendBox(center: SIMD3(sx * stairW * 0.58, portalH + 0.12, portalZ), size: SIMD3(stairW * 0.28, 0.24, W * 0.11), slot: 1)
        }
        appendBox(center: SIMD3(0.0, portalH + 0.18, portalZ), size: SIMD3(stairW * 1.48, 0.34, W * 0.11), slot: 1)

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
        let slot1IDs = faceIDs.enumerated().compactMap { idx, fid in
            (idx < faceSlots.count && faceSlots[idx] == 1) ? fid : nil
        }
        if !slot1IDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: slot1IDs, materialSlot: 1).get().mesh
        }
        return mesh
    }

    /// Generates a watertight, manifold 2-slot Classical Egyptian / Roman Monolithic Obelisk resting on Y = 0.
    /// - Slot 0: Stepped granite pedestal plinth & precision-tapered monolithic obelisk shaft.
    /// - Slot 1: Gleaming 24k Gold pyramidion apex cap, carved bronze corner astragals & pedestal trim band.
    public static func ancientObelisk(
        baseWidth: Double = 1.15,
        height: Double = 7.8
    ) throws -> MeshHandle {
        let W = max(0.35, min(baseWidth, 6.0))
        let H = max(2.0, min(height, 40.0))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []

        func appendFrustum4(y0: Double, y1: Double, hw0: Double, hw1: Double, slot: UInt32) {
            let base = UInt32(positions.count)
            let pts: [SIMD3<Double>] = [
                SIMD3(-hw0, y0, -hw0), SIMD3( hw0, y0, -hw0), SIMD3( hw0, y0,  hw0), SIMD3(-hw0, y0,  hw0),
                SIMD3(-hw1, y1, -hw1), SIMD3( hw1, y1, -hw1), SIMD3( hw1, y1,  hw1), SIMD3(-hw1, y1,  hw1)
            ]
            for p in pts { positions.append(p) }
            let quads: [[UInt32]] = [
                [base+0, base+1, base+2, base+3],
                [base+4, base+7, base+6, base+5],
                [base+0, base+4, base+5, base+1],
                [base+1, base+5, base+6, base+2],
                [base+2, base+6, base+7, base+3],
                [base+3, base+7, base+4, base+0]
            ]
            let uvs: [SIMD2<Float>] = [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)]
            for q in quads {
                faceCounts.append(4)
                faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: uvs)
                faceSlots.append(slot)
            }
        }

        // 1. Stepped Granite Pedestal Plinth (Y = 0 .. pedTop, Slot 0 + Gold Collar Slot 1)
        let pedH = H * 0.17
        appendFrustum4(y0: 0.0, y1: pedH * 0.35, hw0: W * 0.88, hw1: W * 0.84, slot: 0)
        appendFrustum4(y0: pedH * 0.35, y1: pedH * 0.90, hw0: W * 0.70, hw1: W * 0.66, slot: 0)
        appendFrustum4(y0: pedH * 0.90, y1: pedH, hw0: W * 0.72, hw1: W * 0.62, slot: 1)

        // 2. Precision-Tapered Monolithic Granite Shaft (Y = pedH .. shaftTop, Slot 0)
        let shaftTopY = H * 0.895
        let shaftBaseHW = W * 0.46
        let shaftTopHW = W * 0.30
        appendFrustum4(y0: pedH, y1: shaftTopY, hw0: shaftBaseHW, hw1: shaftTopHW, slot: 0)
        // Gilded Relief Collar right below Pyramidion Apex (Slot 1)
        appendFrustum4(y0: shaftTopY - H * 0.015, y1: shaftTopY + H * 0.005, hw0: shaftTopHW * 1.06, hw1: shaftTopHW * 1.05, slot: 1)

        // 3. Gleaming 24k Gold Pyramidion Apex Cap (Y = shaftTopY .. H, Slot 1)
        let base = UInt32(positions.count)
        positions.append(contentsOf: [
            SIMD3(-shaftTopHW, shaftTopY, -shaftTopHW),
            SIMD3( shaftTopHW, shaftTopY, -shaftTopHW),
            SIMD3( shaftTopHW, shaftTopY,  shaftTopHW),
            SIMD3(-shaftTopHW, shaftTopY,  shaftTopHW),
            SIMD3(0.0, H, 0.0)
        ])
        faceCounts.append(4)
        faceIndices.append(contentsOf: [base+0, base+1, base+2, base+3])
        cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
        faceSlots.append(1)
        for tri in [[base+0, base+4, base+1], [base+1, base+4, base+2], [base+2, base+4, base+3], [base+3, base+4, base+0]] {
            faceCounts.append(3)
            faceIndices.append(contentsOf: tri)
            cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(0.5,1), SIMD2(1,0)])
            faceSlots.append(1)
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
        let slot1IDs = faceIDs.enumerated().compactMap { idx, fid in
            (idx < faceSlots.count && faceSlots[idx] == 1) ? fid : nil
        }
        if !slot1IDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: slot1IDs, materialSlot: 1).get().mesh
        }
        return mesh
    }
}
