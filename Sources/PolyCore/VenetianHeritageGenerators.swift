import Foundation
import simd

/// V7.4 Venetian Gothic Architecture & Grand Canal Monument Generators
/// - `venetianPalazzoFacade`: Ornate Venetian Gothic canal-front palazzo with pointed loggia arches, carved Istrian stone balustrades, trefoil rosettes & glowing salon windows.
/// - `grandBellCampanile`: Monumental Piazza San Marco Venetian brick bell tower with fluted pilasters, 4-arch marble belfry loggia, bronze bell & pyramidal copper spire.
public enum VenetianHeritageGenerators {

    private struct Builder {
        var positions: [SIMD3<Double>] = []
        var faces: [[Int]] = []
        var faceSlots: [UInt32] = []

        mutating func addBox(center: SIMD3<Double>, size: SIMD3<Double>, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let b = positions.count
            positions.append(contentsOf: [
                center + SIMD3(-hx, -hy, -hz), center + SIMD3( hx, -hy, -hz),
                center + SIMD3( hx,  hy, -hz), center + SIMD3(-hx,  hy, -hz),
                center + SIMD3(-hx, -hy,  hz), center + SIMD3( hx, -hy,  hz),
                center + SIMD3( hx,  hy,  hz), center + SIMD3(-hx,  hy,  hz)
            ])
            faces.append(contentsOf: [
                [b+4, b+5, b+6, b+7], [b+1, b+0, b+3, b+2],
                [b+5, b+1, b+2, b+6], [b+0, b+4, b+7, b+3],
                [b+7, b+6, b+2, b+3], [b+0, b+1, b+5, b+4]
            ])
            for _ in 0..<6 { faceSlots.append(slot) }
        }

        mutating func addFrustumY(centerBottom: SIMD3<Double>, rBottom: Double, rTop: Double, height: Double, sides: Int, slot: UInt32) {
            let n = max(4, sides)
            let base = positions.count
            for i in 0..<n {
                let a = Double(i) / Double(n) * 2.0 * .pi + (n == 4 ? .pi * 0.25 : 0.0)
                positions.append(centerBottom + SIMD3(cos(a) * rBottom, 0, sin(a) * rBottom))
            }
            for i in 0..<n {
                let a = Double(i) / Double(n) * 2.0 * .pi + (n == 4 ? .pi * 0.25 : 0.0)
                positions.append(centerBottom + SIMD3(cos(a) * rTop, height, sin(a) * rTop))
            }
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([base + i, base + next, base + n + next, base + n + i])
                faceSlots.append(slot)
            }
            if rBottom > 1e-4 {
                faces.append((0..<n).reversed().map { base + $0 })
                faceSlots.append(slot)
            }
            if rTop > 1e-4 {
                faces.append((0..<n).map { base + n + $0 })
                faceSlots.append(slot)
            }
        }

        func build() throws -> MeshHandle {
            var faceCornerCounts: [UInt32] = []
            var faceVertexIndices: [UInt32] = []
            var cornerUVs: [SIMD2<Float>] = []
            faceCornerCounts.reserveCapacity(faces.count)
            for f in faces {
                faceCornerCounts.append(UInt32(f.count))
                for (ci, vi) in f.enumerated() {
                    faceVertexIndices.append(UInt32(vi))
                    cornerUVs.append(SIMD2<Float>((ci == 1 || ci == 2) ? 1 : 0, (ci >= 2) ? 1 : 0))
                }
            }
            var mesh = try MeshHandle.buildFromRaw(
                id: MeshID(),
                positions: positions,
                faceCornerCounts: faceCornerCounts,
                faceVertexIndices: faceVertexIndices,
                cornerUVs: cornerUVs,
                allowReadOnlyFallback: false
            ).get().mesh
            mesh = try mesh.recalculateNormals(outward: true).get().mesh
            let faceIDs = mesh.faces.map(\.id)
            if faceIDs.count == faceSlots.count {
                for slotIdx in UInt32(0)...UInt32(2) {
                    let matching = zip(faceIDs, faceSlots).compactMap { $0.1 == slotIdx ? $0.0 : nil }
                    if !matching.isEmpty {
                        mesh = try mesh.setFaceAttributes(faceIDs: matching, materialSlot: slotIdx).get().mesh
                    }
                }
            }
            return mesh
        }
    }

    // MARK: - 1. Venetian Gothic Palazzo (3 material slots: 0=fresco stucco, 1=Istrian marble arches/trim, 2=glowing salon windows)

    public static func venetianPalazzoFacade(width: Double = 8.4, height: Double = 7.8) throws -> MeshHandle {
        let W = max(4.5, min(20.0, width))
        let H = max(4.5, min(18.0, height))
        let D = W * 0.48
        var b = Builder()

        // Istrian limestone water-gate plinth base (slot 1)
        let baseH = H * 0.14
        b.addBox(center: SIMD3(0, baseH * 0.5, 0), size: SIMD3(W * 1.02, baseH, D * 1.03), slot: 1)

        // Main fresco-plastered palazzo mass (slot 0)
        let bodyH = H * 0.80
        b.addBox(center: SIMD3(0, baseH + bodyH * 0.5, 0), size: SIMD3(W, bodyH, D), slot: 0)

        // Ornate carved marble horizontal stringcourses & roof dentil cornice (slot 1)
        let piano1Y = baseH + bodyH * 0.34
        let piano2Y = baseH + bodyH * 0.68
        let roofY = baseH + bodyH
        b.addBox(center: SIMD3(0, piano1Y, 0), size: SIMD3(W * 1.04, H * 0.025, D * 1.05), slot: 1)
        b.addBox(center: SIMD3(0, piano2Y, 0), size: SIMD3(W * 1.04, H * 0.025, D * 1.05), slot: 1)
        b.addBox(center: SIMD3(0, roofY + H * 0.03, 0), size: SIMD3(W * 1.08, H * 0.06, D * 1.08), slot: 1)
        // Venetian crenellated rooftop merlons along front edge (slot 1)
        let nMerlons = 9
        for i in 0..<nMerlons {
            let mx = -W * 0.46 + Double(i) / Double(nMerlons - 1) * (W * 0.92)
            b.addBox(center: SIMD3(mx, roofY + H * 0.09, D * 0.50), size: SIMD3(W * 0.045, H * 0.075, 0.16), slot: 1)
        }

        // Ground-floor arched canal water-gate portal + flanking warm windows
        let fz = D * 0.505
        b.addBox(center: SIMD3(0, baseH + bodyH * 0.14, fz), size: SIMD3(W * 0.18, bodyH * 0.28, 0.14), slot: 2)
        b.addBox(center: SIMD3(-W * 0.10, baseH + bodyH * 0.14, fz + 0.05), size: SIMD3(0.16, bodyH * 0.30, 0.18), slot: 1)
        b.addBox(center: SIMD3( W * 0.10, baseH + bodyH * 0.14, fz + 0.05), size: SIMD3(0.16, bodyH * 0.30, 0.18), slot: 1)

        // Piano Nobile (1st & 2nd upper stories): Iconic Venetian 4-bay central marble loggia arcade + jutting balustrade balcony!
        for storyY in [piano1Y, piano2Y] {
            let winH = bodyH * 0.25
            let winY = storyY + winH * 0.54
            // Glowing central salon recessed window backdrop (slot 2)
            let loggiaW = W * 0.48
            b.addBox(center: SIMD3(0, winY, fz), size: SIMD3(loggiaW, winH, 0.08), slot: 2)
            // 5 slender Istrian marble columns dividing the 4 Gothic loggia bays (slot 1)
            for c in 0...4 {
                let cx = -loggiaW * 0.5 + Double(c) / 4.0 * loggiaW
                b.addFrustumY(centerBottom: SIMD3(cx, storyY + 0.02, fz + 0.09), rBottom: 0.09, rTop: 0.075, height: winH * 0.85, sides: 8, slot: 1)
            }
            // Gothic pointed arch lintel & quatrefoil spandrel bar above columns (slot 1)
            b.addBox(center: SIMD3(0, storyY + winH * 0.94, fz + 0.09), size: SIMD3(loggiaW * 1.06, winH * 0.16, 0.20), slot: 1)

            // Cantilevered carved marble balcony with balusters on Piano Nobile
            if storyY == piano1Y {
                let balcD = 0.58
                b.addBox(center: SIMD3(0, storyY + 0.03, fz + balcD * 0.5), size: SIMD3(loggiaW * 1.08, 0.12, balcD), slot: 1)
                b.addBox(center: SIMD3(0, storyY + 0.56, fz + balcD), size: SIMD3(loggiaW * 1.08, 0.09, 0.12), slot: 1)
                for k in 0...8 {
                    let bx = -loggiaW * 0.5 + Double(k) / 8.0 * loggiaW
                    b.addFrustumY(centerBottom: SIMD3(bx, storyY + 0.08, fz + balcD), rBottom: 0.045, rTop: 0.045, height: 0.46, sides: 6, slot: 1)
                }
            }

            // Flanking left & right glowing shuttered Venetian windows with marble sills & arch frames
            for sx in [-1.0, 1.0] {
                let wx = sx * (W * 0.37)
                b.addBox(center: SIMD3(wx, winY, fz), size: SIMD3(W * 0.12, winH * 0.88, 0.09), slot: 2)
                b.addBox(center: SIMD3(wx, storyY + 0.06, fz + 0.06), size: SIMD3(W * 0.16, 0.10, 0.18), slot: 1)
                b.addBox(center: SIMD3(wx, storyY + winH * 0.94, fz + 0.05), size: SIMD3(W * 0.15, 0.14, 0.14), slot: 1)
            }
        }

        // Warm tiled low-pitched Venetian roof cap (slot 0)
        b.addFrustumY(centerBottom: SIMD3(0, roofY + H * 0.06, 0), rBottom: W * 0.58, rTop: W * 0.12, height: H * 0.10, sides: 4, slot: 0)

        return try b.build()
    }

    // MARK: - 2. Piazza San Marco Bell Campanile (3 material slots: 0=terracotta brick shaft, 1=Istrian marble belfry, 2=patina copper spire & warm lantern)

    public static func grandBellCampanile(height: Double = 14.8) throws -> MeshHandle {
        let H = max(7.0, min(36.0, height))
        let shaftW = H * 0.165
        var b = Builder()

        // Stepped marble plinth base (slot 1)
        let baseH = H * 0.07
        b.addBox(center: SIMD3(0, baseH * 0.5, 0), size: SIMD3(shaftW * 1.24, baseH, shaftW * 1.24), slot: 1)

        // Towering Venetian terracotta brick shaft with vertical fluted pilaster ribs on all 4 faces (slot 0)
        let shaftH = H * 0.54
        let belfryBaseY = baseH + shaftH
        b.addBox(center: SIMD3(0, baseH + shaftH * 0.5, 0), size: SIMD3(shaftW, shaftH, shaftW), slot: 0)
        for p in [-0.34, 0.0, 0.34] {
            b.addBox(center: SIMD3(p * shaftW, baseH + shaftH * 0.5,  shaftW * 0.51), size: SIMD3(shaftW * 0.10, shaftH * 0.96, 0.10), slot: 0)
            b.addBox(center: SIMD3(p * shaftW, baseH + shaftH * 0.5, -shaftW * 0.51), size: SIMD3(shaftW * 0.10, shaftH * 0.96, 0.10), slot: 0)
            b.addBox(center: SIMD3( shaftW * 0.51, baseH + shaftH * 0.5, p * shaftW), size: SIMD3(0.10, shaftH * 0.96, shaftW * 0.10), slot: 0)
            b.addBox(center: SIMD3(-shaftW * 0.51, baseH + shaftH * 0.5, p * shaftW), size: SIMD3(0.10, shaftH * 0.96, shaftW * 0.10), slot: 0)
        }

        // Carved marble belfry floor cornice & parapet balustrade (slot 1)
        b.addBox(center: SIMD3(0, belfryBaseY + H * 0.015, 0), size: SIMD3(shaftW * 1.22, H * 0.03, shaftW * 1.22), slot: 1)

        // Open 4-Arch Istrian Marble Belfry Loggia (corner piers + intermediate columns + suspended bronze bell!)
        let belfryH = H * 0.145
        let atticBaseY = belfryBaseY + H * 0.03 + belfryH
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                b.addBox(center: SIMD3(sx * shaftW * 0.44, belfryBaseY + H * 0.03 + belfryH * 0.5, sz * shaftW * 0.44), size: SIMD3(shaftW * 0.16, belfryH, shaftW * 0.16), slot: 1)
            }
        }
        // Intermediate belfry columns on all 4 faces
        for side in [-1.0, 1.0] {
            for offset in [-0.16, 0.16] {
                b.addFrustumY(centerBottom: SIMD3(offset * shaftW, belfryBaseY + H * 0.03, side * shaftW * 0.46), rBottom: shaftW * 0.045, rTop: shaftW * 0.04, height: belfryH, sides: 8, slot: 1)
                b.addFrustumY(centerBottom: SIMD3(side * shaftW * 0.46, belfryBaseY + H * 0.03, offset * shaftW), rBottom: shaftW * 0.045, rTop: shaftW * 0.04, height: belfryH, sides: 8, slot: 1)
            }
        }
        // Suspended great bronze bell inside belfry (slot 2)
        b.addFrustumY(centerBottom: SIMD3(0, belfryBaseY + H * 0.06, 0), rBottom: shaftW * 0.24, rTop: shaftW * 0.11, height: belfryH * 0.58, sides: 12, slot: 2)

        // Marble belfry entablature + sculpted Lion-of-St-Mark attic cube (slot 1)
        let atticH = H * 0.075
        b.addBox(center: SIMD3(0, atticBaseY + H * 0.014, 0), size: SIMD3(shaftW * 1.24, H * 0.028, shaftW * 1.24), slot: 1)
        b.addBox(center: SIMD3(0, atticBaseY + H * 0.028 + atticH * 0.5, 0), size: SIMD3(shaftW * 1.04, atticH, shaftW * 1.04), slot: 1)

        // Iconic Steep Pyramidal Patinated-Copper Spire + Gilded Finial Orb & Weathervane (slot 2)
        let spireBaseY = atticBaseY + H * 0.028 + atticH
        let spireH = H - spireBaseY - H * 0.03
        b.addFrustumY(centerBottom: SIMD3(0, spireBaseY, 0), rBottom: shaftW * 0.78, rTop: shaftW * 0.04, height: spireH, sides: 4, slot: 2)
        b.addFrustumY(centerBottom: SIMD3(0, spireBaseY + spireH, 0), rBottom: shaftW * 0.07, rTop: shaftW * 0.015, height: H * 0.045, sides: 8, slot: 1)

        return try b.build()
    }
}
