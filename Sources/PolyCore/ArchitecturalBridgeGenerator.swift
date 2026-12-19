import Foundation
import simd

// MARK: - V3.2 Venetian Arched Bridge, Gondola Boat & Canal Lantern Generators

public enum ArchitecturalBridgeGenerator {

    /// Helper to append a closed extruded ribbon/tube along a 2D (x, y) top/bottom profile extruded along Z in [zMin, zMax].
    /// Strictly watertight manifold with exact outward CCW winding on every quad!
    private static func appendExtrudedArchStrip(
        topPts: [SIMD2<Double>],
        botPts: [SIMD2<Double>],
        zMin: Double,
        zMax: Double,
        materialSlot: UInt32,
        positions: inout [SIMD3<Double>],
        faceCounts: inout [UInt32],
        faceIndices: inout [UInt32],
        cornerUVs: inout [SIMD2<Float>],
        faceSlots: inout [UInt32]
    ) {
        let count = min(topPts.count, botPts.count)
        guard count >= 2 else { return }

        var tF: [UInt32] = []
        var bF: [UInt32] = []
        var tB: [UInt32] = []
        var bB: [UInt32] = []
        tF.reserveCapacity(count)
        bF.reserveCapacity(count)
        tB.reserveCapacity(count)
        bB.reserveCapacity(count)

        for k in 0..<count {
            let pt = topPts[k]
            let pb = botPts[k]
            tF.append(UInt32(positions.count)); positions.append(SIMD3<Double>(pt.x, pt.y, zMax))
            bF.append(UInt32(positions.count)); positions.append(SIMD3<Double>(pb.x, pb.y, zMax))
            tB.append(UInt32(positions.count)); positions.append(SIMD3<Double>(pt.x, pt.y, zMin))
            bB.append(UInt32(positions.count)); positions.append(SIMD3<Double>(pb.x, pb.y, zMin))
        }

        func addQuad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) {
            faceCounts.append(4)
            faceSlots.append(materialSlot)
            let q = [a, b, c, d]
            faceIndices.append(contentsOf: q)
            for idx in q {
                let p = positions[Int(idx)]
                cornerUVs.append(SIMD2<Float>(Float(p.x * 0.25 + 0.5), Float((p.y + p.z) * 0.25 + 0.5)))
            }
        }

        // As k increases, x goes from -halfSpan -> +halfSpan (+X). top > bot (+Y).
        for k in 0..<(count - 1) {
            // Front (+Z): (bF[k], bF[k+1], tF[k+1], tF[k]) -> (+X) x (+Y) = +Z
            addQuad(bF[k], bF[k + 1], tF[k + 1], tF[k])
            // Back (-Z): (bB[k], tB[k], tB[k+1], bB[k+1]) -> (+Y) x (+X) = -Z
            addQuad(bB[k], tB[k], tB[k + 1], bB[k + 1])
            // Top (+Y): (tF[k], tF[k+1], tB[k+1], tB[k]) -> (+X) x (-Z) = +Y
            addQuad(tF[k], tF[k + 1], tB[k + 1], tB[k])
            // Bottom (-Y): (bB[k], bB[k+1], bF[k+1], bF[k]) -> (+X) x (+Z) = -Y
            addQuad(bB[k], bB[k + 1], bF[k + 1], bF[k])
        }

        // Left end cap (-X): (bB[0], bF[0], tF[0], tB[0]) -> (+Z) x (+Y) = -X
        addQuad(bB[0], bF[0], tF[0], tB[0])
        // Right end cap (+X): (bF[last], bB[last], tB[last], tF[last]) -> (-Z) x (+Y) = +X
        let last = count - 1
        addQuad(bF[last], bB[last], tB[last], tF[last])
    }

    // MARK: - 1. Venetian Arched Stone Footbridge

    /// Generates a watertight Venetian arched stone footbridge with curved deck arch, open canal soffit, and twin side parapets.
    public static func archedBridge(
        id: MeshID = MeshID(),
        span: Double = 6.2,
        width: Double = 2.2,
        archRise: Double = 1.45,
        deckThickness: Double = 0.34,
        parapetHeight: Double = 0.68,
        segments: Int = 24
    ) throws -> MeshHandle {
        let totalSpan = max(1.5, span)
        let halfSpan = totalSpan * 0.5
        let w = max(0.6, width)
        let halfW = w * 0.5
        let rise = max(0.35, archRise)
        let thick = max(0.12, min(rise * 0.65, deckThickness))
        let paraH = max(0.15, parapetHeight)
        let paraThick = min(w * 0.16, 0.22)
        let segs = max(8, min(64, segments))

        var deckTop: [SIMD2<Double>] = []
        var deckBot: [SIMD2<Double>] = []
        var paraTop: [SIMD2<Double>] = []
        var paraBot: [SIMD2<Double>] = []

        for s in 0...segs {
            let u = Double(s) / Double(segs) // 0..1
            let x = -halfSpan + u * totalSpan
            let xn = (u * 2.0 - 1.0) // -1..+1
            // Smooth graceful bridge arch profile (1 - xn^2) with raised mid-span
            let archFactor = max(0.0, 1.0 - xn * xn)
            let soffitClearance = max(0.0, archFactor * (rise - thick))
            let topY = thick + archFactor * (rise - thick) + 0.12 * sin(u * .pi)
            let botY = (s == 0 || s == segs) ? 0.0 : soffitClearance

            deckTop.append(SIMD2<Double>(x, topY))
            deckBot.append(SIMD2<Double>(x, botY))
            paraTop.append(SIMD2<Double>(x, topY + paraH))
            paraBot.append(SIMD2<Double>(x, max(botY, topY - 0.08)))
        }

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []

        // Main arched stone deck
        appendExtrudedArchStrip(
            topPts: deckTop,
            botPts: deckBot,
            zMin: -halfW,
            zMax: halfW,
            materialSlot: 0,
            positions: &positions,
            faceCounts: &faceCounts,
            faceIndices: &faceIndices,
            cornerUVs: &cornerUVs,
            faceSlots: &faceSlots
        )

        // Front & Back curved stone parapets
        appendExtrudedArchStrip(
            topPts: paraTop,
            botPts: paraBot,
            zMin: halfW - paraThick,
            zMax: halfW,
            materialSlot: 0,
            positions: &positions,
            faceCounts: &faceCounts,
            faceIndices: &faceIndices,
            cornerUVs: &cornerUVs,
            faceSlots: &faceSlots
        )
        appendExtrudedArchStrip(
            topPts: paraTop,
            botPts: paraBot,
            zMin: -halfW,
            zMax: -halfW + paraThick,
            materialSlot: 0,
            positions: &positions,
            faceCounts: &faceCounts,
            faceIndices: &faceIndices,
            cornerUVs: &cornerUVs,
            faceSlots: &faceSlots
        )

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

    // MARK: - 2. Sleek Curved Gondola Boat Hull

    /// Generates a watertight double-ended Venetian Gondola hull lofted smoothly from stern (-Z) to curved prow (+Z).
    public static func gondolaBoat(
        id: MeshID = MeshID(),
        length: Double = 3.8,
        beam: Double = 0.88,
        height: Double = 0.44,
        prowCurve: Double = 0.52,
        segments: Int = 20
    ) throws -> MeshHandle {
        let len = max(0.8, length)
        let halfLen = len * 0.5
        let halfBeam = max(0.15, beam * 0.5)
        let hullH = max(0.12, height)
        let sheer = max(0.05, prowCurve)
        let segs = max(8, min(48, segments))

        // Closed 8-point cross-section around the hull (keel -> starboard bilge -> starboard gunwale -> deck -> port gunwale -> port bilge)
        let ringN = 8
        var positions: [SIMD3<Double>] = []
        var rings: [[UInt32]] = []

        // Stern tip vertex (-Z)
        let sternTip = UInt32(positions.count)
        positions.append(SIMD3<Double>(0.0, hullH * 0.72 + sheer * 0.75, -halfLen))

        for s in 1..<segs {
            let u = Double(s) / Double(segs) // (0, 1)
            let zn = u * 2.0 - 1.0           // (-1, +1)
            let z = zn * halfLen
            // Graceful pointed gondola beam taper (sin(pi * u)^0.78)
            let wFactor = pow(max(0.02, sin(u * .pi)), 0.78)
            let bw = halfBeam * wFactor
            // Swept-up Venetian sheer curve (higher at prow +Z)
            let endLift = sheer * pow(abs(zn), 2.3) * (zn > 0 ? 1.15 : 0.85)
            let keelY = endLift * 0.55
            let gunwaleY = keelY + hullH * (0.45 + 0.55 * wFactor) + endLift * 0.45
            let deckY = keelY + hullH * 0.35

            // Ordered CCW when viewed from +Z looking toward -Z (so ring[k] -> ring[k+1] builds outward normals)
            let profile: [SIMD3<Double>] = [
                SIMD3<Double>( 0.0,         keelY,                         z), // 0: keel bottom
                SIMD3<Double>( bw * 0.72,   keelY + (gunwaleY - keelY) * 0.28, z), // 1: starboard bilge
                SIMD3<Double>( bw,          gunwaleY,                      z), // 2: starboard outer gunwale
                SIMD3<Double>( bw * 0.82,   gunwaleY,                      z), // 3: starboard inner rim
                SIMD3<Double>( bw * 0.58,   deckY,                         z), // 4: starboard cockpit floor
                SIMD3<Double>(-bw * 0.58,   deckY,                         z), // 5: port cockpit floor
                SIMD3<Double>(-bw * 0.82,   gunwaleY,                      z), // 6: port inner rim
                SIMD3<Double>(-bw,          gunwaleY,                      z), // 7: port outer gunwale
            ]
            // Note: let's keep bilge symmetric by making 8 clean outer+deck vertices:
            // Wait — 8 vertices above already had port bilge missing! Let's make an exact symmetric 8-point closed profile:
            let symProfile: [SIMD3<Double>] = [
                SIMD3<Double>( 0.0,         keelY,                             z), // 0: keel
                SIMD3<Double>( bw * 0.76,   keelY + (gunwaleY - keelY) * 0.34, z), // 1: stbd bilge
                SIMD3<Double>( bw,          gunwaleY,                          z), // 2: stbd gunwale
                SIMD3<Double>( bw * 0.62,   deckY,                             z), // 3: stbd floor
                SIMD3<Double>( 0.0,         deckY,                             z), // 4: center floor
                SIMD3<Double>(-bw * 0.62,   deckY,                             z), // 5: port floor
                SIMD3<Double>(-bw,          gunwaleY,                          z), // 6: port gunwale
                SIMD3<Double>(-bw * 0.76,   keelY + (gunwaleY - keelY) * 0.34, z), // 7: port bilge
            ]
            _ = profile
            let base = UInt32(positions.count)
            positions.append(contentsOf: symProfile)
            rings.append((0..<ringN).map { base + UInt32($0) })
        }

        // Prow tip vertex (+Z)
        let prowTip = UInt32(positions.count)
        positions.append(SIMD3<Double>(0.0, hullH * 0.82 + sheer * 1.15, halfLen))

        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        let invLen = 1.0 / len

        func uvFor(_ idx: UInt32) -> SIMD2<Float> {
            let p = positions[Int(idx)]
            return SIMD2<Float>(Float(p.z * invLen + 0.5), Float(p.x * invLen + 0.5))
        }

        // Stern cap fan connecting sternTip to rings[0]
        let firstRing = rings[0]
        for i in 0..<ringN {
            let next = (i + 1) % ringN
            faceCounts.append(3)
            let tri = [sternTip, firstRing[next], firstRing[i]]
            faceIndices.append(contentsOf: tri)
            cornerUVs.append(contentsOf: tri.map(uvFor))
        }

        // Lofted hull strips between consecutive rings
        for rIdx in 0..<(rings.count - 1) {
            let rA = rings[rIdx]
            let rB = rings[rIdx + 1]
            for i in 0..<ringN {
                let next = (i + 1) % ringN
                faceCounts.append(4)
                let q = [rA[i], rA[next], rB[next], rB[i]]
                faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: q.map(uvFor))
            }
        }

        // Prow cap fan connecting last ring to prowTip
        let lastRing = rings[rings.count - 1]
        for i in 0..<ringN {
            let next = (i + 1) % ringN
            faceCounts.append(3)
            let tri = [prowTip, lastRing[i], lastRing[next]]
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
        let oriented = (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        let allFaces = oriented.faces.map(\.id)
        return (try? oriented.setFaceAttributes(faceIDs: allFaces, smooth: true).get().mesh) ?? oriented
    }

    // MARK: - 3. Ornate Canal Lantern Post (2 Material Slots: 0=WroughtIron, 1=LanternGlass)

    /// Generates a watertight ornate canal streetlamp post resting on `Y = 0` with material slot 0 (iron) and slot 1 (glowing glass lantern).
    public static func lanternPost(
        id: MeshID = MeshID(),
        height: Double = 3.2,
        baseRadius: Double = 0.18,
        armReach: Double = 0.42
    ) throws -> MeshHandle {
        let h = max(1.2, height)
        let rBase = max(0.06, baseRadius)
        let reach = max(0.0, armReach)

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []

        func appendRevolvedSolid(
            centerXZ: SIMD2<Double>,
            profileRY: [(r: Double, y: Double)],
            sides: Int,
            slot: UInt32
        ) {
            guard profileRY.count >= 2 else { return }
            let n = max(6, sides)
            var rings: [[UInt32]] = []
            let step = (2.0 * .pi) / Double(n)
            for (rad, y) in profileRY {
                var ring: [UInt32] = []
                for i in 0..<n {
                    let a = Double(i) * step
                    ring.append(UInt32(positions.count))
                    positions.append(SIMD3<Double>(centerXZ.x + rad * cos(a), y, centerXZ.y - rad * sin(a)))
                }
                rings.append(ring)
            }
            func uvFor(_ idx: UInt32) -> SIMD2<Float> {
                let p = positions[Int(idx)]
                return SIMD2<Float>(Float(p.x + 0.5), Float(p.y / h))
            }
            // Bottom cap (-Y)
            let botRev = Array(rings[0].reversed())
            faceCounts.append(UInt32(n))
            faceSlots.append(slot)
            faceIndices.append(contentsOf: botRev)
            cornerUVs.append(contentsOf: botRev.map(uvFor))

            // Side quads
            for k in 0..<(rings.count - 1) {
                let lo = rings[k]
                let hi = rings[k + 1]
                for i in 0..<n {
                    let next = (i + 1) % n
                    faceCounts.append(4)
                    faceSlots.append(slot)
                    let q = [lo[i], lo[next], hi[next], hi[i]]
                    faceIndices.append(contentsOf: q)
                    cornerUVs.append(contentsOf: q.map(uvFor))
                }
            }
            // Top cap (+Y)
            let topRing = rings[rings.count - 1]
            faceCounts.append(UInt32(n))
            faceSlots.append(slot)
            faceIndices.append(contentsOf: topRing)
            cornerUVs.append(contentsOf: topRing.map(uvFor))
        }

        // 1. Tapering octagonal wrought-iron lamppost shaft (Slot 0)
        appendRevolvedSolid(
            centerXZ: .zero,
            profileRY: [
                (rBase,        0.0),
                (rBase,        h * 0.08),
                (rBase * 0.72, h * 0.14),
                (rBase * 0.56, h * 0.24),
                (rBase * 0.36, h * 0.30),
                (rBase * 0.26, h * 0.88),
                (rBase * 0.42, h * 0.92),
                (rBase * 0.18, h)
            ],
            sides: 8,
            slot: 0
        )

        // 2. Bracket arm extending along +X (Slot 0)
        if reach > 0.02 {
            let armY = h * 0.90
            let armR = rBase * 0.16
            let topPts = [SIMD2<Double>(0.0, armY + armR), SIMD2<Double>(reach, armY + armR)]
            let botPts = [SIMD2<Double>(0.0, armY - armR), SIMD2<Double>(reach, armY - armR)]
            appendExtrudedArchStrip(
                topPts: topPts,
                botPts: botPts,
                zMin: -armR,
                zMax: armR,
                materialSlot: 0,
                positions: &positions,
                faceCounts: &faceCounts,
                faceIndices: &faceIndices,
                cornerUVs: &cornerUVs,
                faceSlots: &faceSlots
            )
        }

        // 3. Hanging Hexagonal Glass Lantern Housing (Slot 1: Emissive/Glass) + Iron Cap (Slot 0)
        let lanternCenter = SIMD2<Double>(reach, 0.0)
        let lanternTopY = h * 0.86
        let lanternBotY = h * 0.68
        let lanternR = max(0.11, rBase * 0.88)

        appendRevolvedSolid(
            centerXZ: lanternCenter,
            profileRY: [
                (lanternR * 0.55, lanternBotY),
                (lanternR,        lanternTopY - 0.04)
            ],
            sides: 6,
            slot: 1
        )
        // Lantern iron cap roof & finial (Slot 0)
        appendRevolvedSolid(
            centerXZ: lanternCenter,
            profileRY: [
                (lanternR * 1.25, lanternTopY - 0.04),
                (lanternR * 0.55, lanternTopY + 0.10),
                (lanternR * 0.14, lanternTopY + 0.18)
            ],
            sides: 6,
            slot: 0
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
        // Apply per-face material slots (0 = wrought iron, 1 = glowing glass)
        let faces = mesh.faces
        let glassFaceIDs = faces.enumerated().compactMap { idx, f in
            (idx < faceSlots.count && faceSlots[idx] == 1) ? f.id : nil
        }
        if !glassFaceIDs.isEmpty {
            mesh = (try? mesh.setFaceAttributes(faceIDs: glassFaceIDs, materialSlot: 1).get().mesh) ?? mesh
        }
        return mesh
    }
}
