import Foundation
import simd
import PolyGeometry

// ============================================================================
// V4.4 Precision Optical & Industrial Design Generators
// Watertight, manifold, multi-slot Leica-style Rangefinder Camera & Prime Lens
// ============================================================================

public enum OpticalEquipmentGenerators {

    /// Generates a watertight, manifold 3-slot Classic Rangefinder Camera Body resting on Y = 0 (facing +Z).
    /// - Slot 0: Machined satin-metal top plate, base plate, knurled dials, cold shoe, and rewind crank.
    /// - Slot 1: Textured vulcanite / carbon-fiber mid-body grip chassis & red/brass shutter release accent.
    /// - Slot 2: Optical glass viewfinder & rangefinder windows.
    public static func vintageCamera(
        width: Double = 1.42,
        height: Double = 0.80,
        depth: Double = 0.36,
        segments: Int = 24
    ) throws -> MeshHandle {
        let W = max(0.6, min(width, 4.0))
        let H = max(0.35, min(height, 2.4))
        let D = max(0.18, min(depth, 1.4))
        let segs = max(12, min(segments, 40))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        // Extruded stadium / rounded-end camera silhouette along Y (matches classic Leica M rounded ends!)
        func addStadiumPrism(yBot: Double, yTop: Double, totalW: Double, totalD: Double, slot: UInt32) {
            let rEnd = totalD * 0.5
            let straightHalf = max(0.02, totalW * 0.5 - rEnd)
            let halfSegs = max(6, segs / 2)
            var ringXZ: [(Double, Double)] = []
            // Right semicircle (+X, angle -pi/2 -> +pi/2)
            for i in 0...halfSegs {
                let a = -0.5 * .pi + (Double(i) / Double(halfSegs)) * .pi
                ringXZ.append((straightHalf + rEnd * cos(a), rEnd * sin(a)))
            }
            // Left semicircle (-X, angle +pi/2 -> 3pi/2)
            for i in 0...halfSegs {
                let a = 0.5 * .pi + (Double(i) / Double(halfSegs)) * .pi
                ringXZ.append((-straightHalf + rEnd * cos(a), rEnd * sin(a)))
            }
            let nP = ringXZ.count
            let botCenter = UInt32(positions.count); positions.append(SIMD3(0, yBot, 0))
            let topCenter = UInt32(positions.count); positions.append(SIMD3(0, yTop, 0))
            let r0 = UInt32(positions.count)
            for p in ringXZ { positions.append(SIMD3(p.0, yBot, p.1)) }
            let r1 = UInt32(positions.count)
            for p in ringXZ { positions.append(SIMD3(p.0, yTop, p.1)) }

            for i in 0..<nP {
                let inx = (i + 1) % nP
                let u0 = Float(i) / Float(nP)
                let u1 = Float(i + 1) / Float(nP)
                // Side quad
                faceCounts.append(4)
                faceIndices.append(contentsOf: [r0 + UInt32(i), r1 + UInt32(i), r1 + UInt32(inx), r0 + UInt32(inx)])
                cornerUVs.append(contentsOf: [SIMD2(u0, 0), SIMD2(u0, 1), SIMD2(u1, 1), SIMD2(u1, 0)])
                faceSlots.append(slot)
                faceSmooth.append(true)
                // Bottom cap (-Y)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [botCenter, r0 + UInt32(i), r0 + UInt32(inx)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(u0, 0), SIMD2(u1, 0)])
                faceSlots.append(slot)
                faceSmooth.append(false)
                // Top cap (+Y)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [topCenter, r1 + UInt32(inx), r1 + UInt32(i)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(u1, 1), SIMD2(u0, 1)])
                faceSlots.append(slot)
                faceSmooth.append(false)
            }
        }

        func addCylinderY(cx: Double, cz: Double, yBot: Double, yTop: Double, rBot: Double, rTop: Double, slot: UInt32) {
            let botC = UInt32(positions.count); positions.append(SIMD3(cx, yBot, cz))
            let topC = UInt32(positions.count); positions.append(SIMD3(cx, yTop, cz))
            let r0 = UInt32(positions.count)
            for s in 0..<segs {
                let a = (Double(s) / Double(segs)) * 2.0 * .pi
                positions.append(SIMD3(cx + rBot * cos(a), yBot, cz + rBot * sin(a)))
            }
            let r1 = UInt32(positions.count)
            for s in 0..<segs {
                let a = (Double(s) / Double(segs)) * 2.0 * .pi
                positions.append(SIMD3(cx + rTop * cos(a), yTop, cz + rTop * sin(a)))
            }
            for s in 0..<segs {
                let sn = (s + 1) % segs
                faceCounts.append(4)
                faceIndices.append(contentsOf: [r0 + UInt32(s), r1 + UInt32(s), r1 + UInt32(sn), r0 + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(0,1), SIMD2(1,1), SIMD2(1,0)])
                faceSlots.append(slot); faceSmooth.append(true)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [botC, r0 + UInt32(s), r0 + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(0,0), SIMD2(1,0)])
                faceSlots.append(slot); faceSmooth.append(false)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [topC, r1 + UInt32(sn), r1 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(1,1), SIMD2(0,1)])
                faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        func addCylinderZ(cx: Double, cy: Double, z0: Double, z1: Double, rad: Double, slot: UInt32) {
            let c0 = UInt32(positions.count); positions.append(SIMD3(cx, cy, z0))
            let c1 = UInt32(positions.count); positions.append(SIMD3(cx, cy, z1))
            let r0 = UInt32(positions.count)
            for s in 0..<segs {
                let a = (Double(s) / Double(segs)) * 2.0 * .pi
                positions.append(SIMD3(cx + rad * cos(a), cy + rad * sin(a), z0))
            }
            let r1 = UInt32(positions.count)
            for s in 0..<segs {
                let a = (Double(s) / Double(segs)) * 2.0 * .pi
                positions.append(SIMD3(cx + rad * cos(a), cy + rad * sin(a), z1))
            }
            for s in 0..<segs {
                let sn = (s + 1) % segs
                faceCounts.append(4)
                faceIndices.append(contentsOf: [r0 + UInt32(s), r0 + UInt32(sn), r1 + UInt32(sn), r1 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
                faceSlots.append(slot); faceSmooth.append(true)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [c0, r0 + UInt32(sn), r0 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(1,0), SIMD2(0,0)])
                faceSlots.append(slot); faceSmooth.append(false)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [c1, r1 + UInt32(s), r1 + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(0,1), SIMD2(1,1)])
                faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        func appendBox(center: SIMD3<Double>, size: SIMD3<Double>, slot: UInt32) {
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
                faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        // 1. Machined Base Plate (Slot 0) + Textured Leatherette/Carbon Chassis (Slot 1) + Satin Top Plate (Slot 0)
        let baseH = H * 0.11
        let topPlateStart = H * 0.72
        addStadiumPrism(yBot: 0.0, yTop: baseH, totalW: W, totalD: D, slot: 0)
        addStadiumPrism(yBot: baseH, yTop: topPlateStart, totalW: W * 0.992, totalD: D * 0.992, slot: 1)
        addStadiumPrism(yBot: topPlateStart, yTop: H, totalW: W, totalD: D, slot: 0)

        // 2. Front Bayonet Lens Mount Ring on +Z face (Slot 0)
        addCylinderZ(cx: 0.0, cy: H * 0.43, z0: D * 0.44, z1: D * 0.56, rad: H * 0.34, slot: 0)

        // 3. Top-Deck Machined Dials: Shutter Speed Dial, Film Advance Collar, Rewind Knob & Hot-Shoe (Slot 0)
        addCylinderY(cx: -W * 0.22, cz: 0.0, yBot: H - 0.01, yTop: H + H * 0.13, rBot: D * 0.28, rTop: D * 0.27, slot: 0)
        addCylinderY(cx: -W * 0.38, cz: 0.0, yBot: H - 0.01, yTop: H + H * 0.11, rBot: D * 0.24, rTop: D * 0.22, slot: 0)
        // Shutter Release Button crowning right-hand dial (Slot 1 accent / Slot 0 collar)
        addCylinderY(cx: -W * 0.38, cz: 0.0, yBot: H + H * 0.10, yTop: H + H * 0.18, rBot: D * 0.11, rTop: D * 0.10, slot: 0)
        // Left-side Film Rewind Knob
        addCylinderY(cx: W * 0.36, cz: 0.0, yBot: H - 0.01, yTop: H + H * 0.16, rBot: D * 0.23, rTop: D * 0.26, slot: 0)
        // Center Accessory Cold-Shoe Mount
        appendBox(center: SIMD3(0.0, H + H * 0.035, 0.0), size: SIMD3(W * 0.16, H * 0.07, D * 0.52), slot: 0)

        // 4. Optical Rangefinder Viewfinder Windows on Front Top Plate (+Z, Slot 2)
        appendBox(center: SIMD3(W * 0.28, H * 0.86, D * 0.49), size: SIMD3(W * 0.14, H * 0.15, D * 0.08), slot: 2)
        appendBox(center: SIMD3(W * 0.09, H * 0.86, D * 0.49), size: SIMD3(W * 0.09, H * 0.12, D * 0.08), slot: 2)
        appendBox(center: SIMD3(-W * 0.16, H * 0.86, D * 0.49), size: SIMD3(W * 0.07, H * 0.10, D * 0.08), slot: 2)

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
        for sv: UInt32 in [1, 2] {
            let sIDs = faceIDs.enumerated().compactMap { idx, fid in
                (idx < faceSlots.count && faceSlots[idx] == sv) ? fid : nil
            }
            if !sIDs.isEmpty {
                mesh = try mesh.setFaceAttributes(faceIDs: sIDs, materialSlot: sv).get().mesh
            }
        }
        return mesh
    }

    /// Generates a watertight, manifold 3-slot Prime Cinema Camera Lens Barrel resting vertically on Y = 0 (optical axis along +Y).
    /// Rotate X by +90° to mount horizontally onto a camera body facing +Z, or stand upright as a secondary lens!
    /// - Slot 0: Anodized black machined aluminum barrel, ribbed focus/aperture rings, and deep lens hood.
    /// - Slot 1: Machined satin-chrome / brass bayonet flange & engraved focus-ring accent collars.
    /// - Slot 2: Curved multi-coated front optical glass element (engineered for Thin-Film Iridescence + Spectral Dispersion!).
    public static func cameraLens(
        radius: Double = 0.28,
        length: Double = 0.64,
        segments: Int = 36
    ) throws -> MeshHandle {
        let r = max(0.10, min(radius, 1.5))
        let L = max(0.20, min(length, 3.0))
        let segs = max(16, min(segments, 64))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []

        func addRevolvedShell(profile: [(r: Double, y: Double)], slot: UInt32) {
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
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(0,0), SIMD2(1,0)])
                faceSlots.append(slot)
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
                }
            }
            let lastR = rStart + UInt32((nP - 1) * segs)
            for s in 0..<segs {
                let sn = (s + 1) % segs
                faceCounts.append(3)
                faceIndices.append(contentsOf: [topIdx, lastR + UInt32(sn), lastR + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(1,1), SIMD2(0,1)])
                faceSlots.append(slot)
            }
        }

        // 1. Slot 1: Machined Chrome Bayonet Flange Base
        let flangeProfile: [(r: Double, y: Double)] = [
            (r * 0.80, 0.0),
            (r * 0.94, L * 0.04),
            (r * 0.94, L * 0.11),
            (r * 0.88, L * 0.12)
        ]
        addRevolvedShell(profile: flangeProfile, slot: 1)

        // 2. Slot 0: Precision Stepped Black-Anodized Optical Barrel + Focus/Aperture Rings + Recessed Filter Lip
        let barrelProfile: [(r: Double, y: Double)] = [
            (r * 0.88, L * 0.11),
            (r * 0.96, L * 0.16),
            (r * 0.96, L * 0.28), // Aperture click ring
            (r * 0.91, L * 0.30),
            (r * 0.91, L * 0.37), // Depth-of-field scale band
            (r * 1.02, L * 0.40),
            (r * 1.02, L * 0.66), // Wide knurled manual focus ring
            (r * 0.96, L * 0.69),
            (r * 1.05, L * 0.74), // Flared lens front crown & hood
            (r * 1.06, L),
            (r * 0.92, L),
            (r * 0.86, L * 0.86),
            (r * 0.76, L * 0.82)
        ]
        addRevolvedShell(profile: barrelProfile, slot: 0)

        // 3. Slot 1: Signature Precision Accent Collar Ring around the barrel
        let accentProfile: [(r: Double, y: Double)] = [
            (r * 0.915, L * 0.31),
            (r * 0.945, L * 0.32),
            (r * 0.945, L * 0.36),
            (r * 0.915, L * 0.37)
        ]
        addRevolvedShell(profile: accentProfile, slot: 1)

        // 4. Slot 2: Curved Meniscus Multi-Coated Front Optical Glass Element!
        let glassBaseY = L * 0.83
        let glassDomeH = L * 0.14
        let glassProfile: [(r: Double, y: Double)] = [
            (r * 0.76, glassBaseY),
            (r * 0.82, glassBaseY + glassDomeH * 0.20),
            (r * 0.66, glassBaseY + glassDomeH * 0.62),
            (r * 0.40, glassBaseY + glassDomeH * 0.88),
            (r * 0.14, glassBaseY + glassDomeH)
        ]
        addRevolvedShell(profile: glassProfile, slot: 2)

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
        if !faceIDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: faceIDs, smooth: true).get().mesh
        }
        for sv: UInt32 in [1, 2] {
            let sIDs = faceIDs.enumerated().compactMap { idx, fid in
                (idx < faceSlots.count && faceSlots[idx] == sv) ? fid : nil
            }
            if !sIDs.isEmpty {
                mesh = try mesh.setFaceAttributes(faceIDs: sIDs, materialSlot: sv).get().mesh
            }
        }
        return mesh
    }
}
