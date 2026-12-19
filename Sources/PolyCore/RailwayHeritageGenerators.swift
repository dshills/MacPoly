import Foundation
import simd
import PolyGeometry

// ============================================================================
// V4.8 Alpine Railway Heritage & Civil Engineering Generators
// Watertight, manifold Express Steam Locomotive & Multi-Arch Stone Viaduct
// ============================================================================

public enum RailwayHeritageGenerators {

    /// Generates a watertight, manifold 3-slot 19th-Century Express Steam Locomotive resting on rail top Y = 0 (facing +Z).
    /// - Slot 0: Matte midnight-iron cylindrical boiler, smokebox, flared chimney stack, engineer cab, running boards & cowcatcher.
    /// - Slot 1: Polished brass boiler bands, domes, whistle, bell, coupling rods & 6 coupled steel driving wheels + 4 pilot wheels.
    /// - Slot 2: Blazing golden headlamp lens & glowing firebox cab windows.
    public static func steamLocomotive(
        length: Double = 9.2,
        width: Double = 2.45,
        height: Double = 3.75,
        segments: Int = 28
    ) throws -> MeshHandle {
        let L = max(4.0, min(length, 24.0))
        let W = max(1.2, min(width, 6.0))
        let H = max(1.8, min(height, 10.0))
        let segs = max(16, min(segments, 40))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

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

        func appendCylinder(p0: SIMD3<Double>, p1: SIMD3<Double>, r0: Double, r1: Double, sides: Int, slot: UInt32) {
            let axis = p1 - p0
            let len = simd_length(axis)
            guard len > 1e-6 else { return }
            let dir = axis / len
            let upRef = abs(dir.y) < 0.92 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(1, 0, 0)
            let right = simd_normalize(simd_cross(upRef, dir))
            let fwd = simd_cross(dir, right)
            let c0 = UInt32(positions.count); positions.append(p0)
            let c1 = UInt32(positions.count); positions.append(p1)
            let ring0 = UInt32(positions.count)
            for s in 0..<sides {
                let a = (Double(s) / Double(sides)) * 2.0 * .pi
                positions.append(p0 + (right * cos(a) + fwd * sin(a)) * r0)
            }
            let ring1 = UInt32(positions.count)
            for s in 0..<sides {
                let a = (Double(s) / Double(sides)) * 2.0 * .pi
                positions.append(p1 + (right * cos(a) + fwd * sin(a)) * r1)
            }
            for s in 0..<sides {
                let sn = (s + 1) % sides
                faceCounts.append(4)
                faceIndices.append(contentsOf: [ring0 + UInt32(s), ring0 + UInt32(sn), ring1 + UInt32(sn), ring1 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
                faceSlots.append(slot); faceSmooth.append(true)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [c0, ring0 + UInt32(sn), ring0 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(1,0), SIMD2(0,0)])
                faceSlots.append(slot); faceSmooth.append(false)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [c1, ring1 + UInt32(s), ring1 + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(0,1), SIMD2(1,1)])
                faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        // Key reference heights (resting cleanly on rail top Y = 0!)
        let driverR = H * 0.215
        let pilotR = H * 0.115
        let frameY = driverR * 1.45
        let boilerR = W * 0.36
        let boilerY = frameY + boilerR * 0.92
        let gaugeHalfX = W * 0.36

        // 1. Heavy Cast-Iron Chassis Frame, Buffer Beam & Side Running Boards (Slot 0)
        appendBox(center: SIMD3(0.0, frameY, 0.0), size: SIMD3(W * 0.72, H * 0.12, L * 0.90), slot: 0)
        // Side Running Boards flanking the boiler
        for sx in [-1.0, 1.0] {
            appendBox(center: SIMD3(sx * W * 0.44, frameY + H * 0.08, L * 0.04), size: SIMD3(W * 0.16, H * 0.045, L * 0.78), slot: 0)
            // Twin Front Buffers (Slot 1 brass)
            appendCylinder(p0: SIMD3(sx * gaugeHalfX * 0.85, frameY, L * 0.44), p1: SIMD3(sx * gaugeHalfX * 0.85, frameY, L * 0.51), r0: W * 0.055, r1: W * 0.075, sides: 12, slot: 1)
        }
        // Classic Slanted V-Shaped Cowcatcher Pilot at Front (+Z, Slot 0)
        appendBox(center: SIMD3(0.0, frameY * 0.42, L * 0.45), size: SIMD3(W * 0.78, frameY * 0.52, L * 0.08), slot: 0)
        appendBox(center: SIMD3(0.0, frameY * 0.24, L * 0.48), size: SIMD3(W * 0.62, frameY * 0.24, L * 0.07), slot: 0)

        // 2. Horizontal Cylindrical Boiler Barrel + Smokebox Door (Slot 0)
        let boilerBackZ = -L * 0.22
        let boilerFrontZ = L * 0.36
        appendCylinder(p0: SIMD3(0.0, boilerY, boilerBackZ), p1: SIMD3(0.0, boilerY, boilerFrontZ), r0: boilerR, r1: boilerR, sides: segs, slot: 0)
        // Domed Smokebox Front Plate & Brass Handwheel Latch
        appendCylinder(p0: SIMD3(0.0, boilerY, boilerFrontZ - 0.02), p1: SIMD3(0.0, boilerY, boilerFrontZ + L * 0.035), r0: boilerR * 0.88, r1: boilerR * 0.62, sides: segs, slot: 0)
        appendCylinder(p0: SIMD3(0.0, boilerY, boilerFrontZ + L * 0.03), p1: SIMD3(0.0, boilerY, boilerFrontZ + L * 0.055), r0: boilerR * 0.18, r1: boilerR * 0.18, sides: 12, slot: 1)

        // 3. Polished Brass Boiler Bands, Steam Dome, Sand Dome & Flared Chimney Smokestack (Slots 0 & 1)
        for bandFrac in [0.15, 0.42, 0.68, 0.88] {
            let bz = boilerBackZ + bandFrac * (boilerFrontZ - boilerBackZ)
            appendCylinder(p0: SIMD3(0.0, boilerY, bz - 0.045), p1: SIMD3(0.0, boilerY, bz + 0.045), r0: boilerR * 1.035, r1: boilerR * 1.035, sides: segs, slot: 1)
        }
        // Iconic Flared Smokestack Chimney at Front Smokebox (+Z, Slot 0 + Brass Lip Slot 1)
        let stackZ = boilerFrontZ - L * 0.065
        let stackBaseY = boilerY + boilerR * 0.78
        appendCylinder(p0: SIMD3(0.0, stackBaseY, stackZ), p1: SIMD3(0.0, H * 0.94, stackZ), r0: boilerR * 0.26, r1: boilerR * 0.36, sides: 20, slot: 0)
        appendCylinder(p0: SIMD3(0.0, H * 0.93, stackZ), p1: SIMD3(0.0, H, stackZ), r0: boilerR * 0.37, r1: boilerR * 0.42, sides: 20, slot: 1)

        // Polished Brass Steam Dome & Sand Dome crowning the boiler (Slot 1)
        appendCylinder(p0: SIMD3(0.0, stackBaseY, boilerBackZ + L * 0.22), p1: SIMD3(0.0, H * 0.88, boilerBackZ + L * 0.22), r0: boilerR * 0.36, r1: boilerR * 0.31, sides: 20, slot: 1)
        appendCylinder(p0: SIMD3(0.0, H * 0.87, boilerBackZ + L * 0.22), p1: SIMD3(0.0, H * 0.93, boilerBackZ + L * 0.22), r0: boilerR * 0.30, r1: boilerR * 0.10, sides: 18, slot: 1)
        appendCylinder(p0: SIMD3(0.0, stackBaseY, boilerBackZ + L * 0.38), p1: SIMD3(0.0, H * 0.84, boilerBackZ + L * 0.38), r0: boilerR * 0.28, r1: boilerR * 0.26, sides: 18, slot: 1)

        // 4. Engineer's Cab with Overhanging Roof & Glowing Firebox Side/Front Windows (Slots 0 & 2)
        let cabZ0 = -L * 0.48
        let cabZ1 = -L * 0.19
        let cabCenterZ = 0.5 * (cabZ0 + cabZ1)
        let cabLen = cabZ1 - cabZ0
        let cabBotY = frameY + H * 0.06
        let cabTopY = H * 0.92
        appendBox(center: SIMD3(0.0, 0.5 * (cabBotY + cabTopY), cabCenterZ), size: SIMD3(W * 0.94, cabTopY - cabBotY, cabLen), slot: 0)
        // Curved Overhanging Cab Roof
        appendBox(center: SIMD3(0.0, cabTopY + H * 0.035, cabCenterZ - 0.04), size: SIMD3(W * 1.06, H * 0.075, cabLen * 1.14), slot: 0)
        // Glowing Ember Firebox Cab Windows on Left/Right & Front Spectacle Plates (Slot 2)
        appendBox(center: SIMD3(0.0, cabBotY + (cabTopY - cabBotY) * 0.62, cabCenterZ), size: SIMD3(W * 0.96, (cabTopY - cabBotY) * 0.36, cabLen * 0.58), slot: 2)
        appendBox(center: SIMD3(0.0, cabBotY + (cabTopY - cabBotY) * 0.68, cabZ1 + 0.015), size: SIMD3(W * 0.62, (cabTopY - cabBotY) * 0.28, 0.05), slot: 2)

        // 5. Blazing Golden Express Headlamp mounted high on Smokebox Front (+Z, Slots 1 & 2)
        let lampY = boilerY + boilerR * 0.88
        let lampZ = boilerFrontZ + L * 0.01
        appendCylinder(p0: SIMD3(0.0, lampY, lampZ - 0.14), p1: SIMD3(0.0, lampY, lampZ + 0.14), r0: boilerR * 0.25, r1: boilerR * 0.27, sides: 20, slot: 1)
        appendCylinder(p0: SIMD3(0.0, lampY, lampZ + 0.12), p1: SIMD3(0.0, lampY, lampZ + 0.17), r0: boilerR * 0.22, r1: boilerR * 0.20, sides: 20, slot: 2)

        // 6. Six Coupled Steel/Brass Driving Wheels (4-6-0 Express Wheel Arrangement!) + Side Connecting Rods + Steam Cylinders!
        let wheelThick = W * 0.085
        let driverZs: [Double] = [-L * 0.16, L * 0.02, L * 0.20]
        for wz in driverZs {
            for sx in [-1.0, 1.0] {
                let xIn = sx * (gaugeHalfX - wheelThick * 0.5)
                let xOut = sx * (gaugeHalfX + wheelThick * 0.5)
                // Steel wheel rim & hub (Slot 1)
                appendCylinder(p0: SIMD3(xIn, driverR, wz), p1: SIMD3(xOut, driverR, wz), r0: driverR, r1: driverR, sides: 22, slot: 1)
                appendCylinder(p0: SIMD3(xIn - sx * 0.02, driverR, wz), p1: SIMD3(xOut + sx * 0.03, driverR, wz), r0: driverR * 0.34, r1: driverR * 0.34, sides: 14, slot: 0)
            }
            // Cross axle
            appendCylinder(p0: SIMD3(-gaugeHalfX, driverR, wz), p1: SIMD3(gaugeHalfX, driverR, wz), r0: driverR * 0.16, r1: driverR * 0.16, sides: 10, slot: 0)
        }
        // Side Brass Coupling & Drive Rods linking all 3 driving wheels + Front Steam Cylinders!
        for sx in [-1.0, 1.0] {
            let rodX = sx * (gaugeHalfX + wheelThick * 0.72)
            appendBox(center: SIMD3(rodX, driverR * 0.88, L * 0.08), size: SIMD3(0.055, driverR * 0.18, L * 0.52), slot: 1)
            // Front External Steam Cylinder Chests (Slot 0)
            appendCylinder(p0: SIMD3(sx * (gaugeHalfX + 0.12), pilotR * 1.45, L * 0.28), p1: SIMD3(sx * (gaugeHalfX + 0.12), pilotR * 1.45, L * 0.40), r0: driverR * 0.42, r1: driverR * 0.42, sides: 16, slot: 0)
        }
        // 4 Leading Pilot Bogie Wheels + 2 Trailing Cab Wheels resting cleanly on Y = 0!
        for wz in [L * 0.31, L * 0.40, -L * 0.38] {
            for sx in [-1.0, 1.0] {
                let xIn = sx * (gaugeHalfX - wheelThick * 0.45)
                let xOut = sx * (gaugeHalfX + wheelThick * 0.45)
                appendCylinder(p0: SIMD3(xIn, pilotR, wz), p1: SIMD3(xOut, pilotR, wz), r0: pilotR, r1: pilotR, sides: 16, slot: 1)
            }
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

    /// Generates a watertight, manifold 2-slot Multi-Arch Alpine Stone Railway Viaduct resting on Y = 0 aligned along X!
    /// - Slot 0: Towering battered stone masonry piers, semicircular arch rings, spandrel walls & parapet coping.
    /// - Slot 1: Parallel twin steel railway rails & timber sleepers laid cleanly along the deck top at Y = height!
    public static func stoneViaduct(
        span: Double = 30.0,
        width: Double = 3.8,
        height: Double = 9.5,
        arches: Int = 5,
        segments: Int = 18
    ) throws -> MeshHandle {
        let L = max(8.0, min(span, 120.0))
        let W = max(1.8, min(width, 12.0))
        let H = max(3.0, min(height, 36.0))
        let nArches = max(1, min(arches, 12))
        let archSegs = max(8, min(segments, 28))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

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

        let bayPitch = L / Double(nArches)
        let pierW = bayPitch * 0.28
        let openSpan = bayPitch - pierW
        let archR = openSpan * 0.50
        let deckThick = max(0.55, H * 0.11)
        let deckBotY = H - deckThick
        let springY = max(1.0, deckBotY - archR - 0.15)

        // 1. Towering Stone Piers rising seamlessly from foundation plinth to deck soffit (nArches + 1 piers, Slot 0)
        for pi in 0...nArches {
            let px = -L * 0.5 + Double(pi) * bayPitch
            // Battered foundation plinth + continuous masonry pier & spandrel pillar up to deckBotY
            appendBox(center: SIMD3(px, 0.6, 0.0), size: SIMD3(pierW * 1.24, 1.2, W * 1.18), slot: 0)
            appendBox(center: SIMD3(px, deckBotY * 0.5, 0.0), size: SIMD3(pierW, deckBotY, W), slot: 0)
            // Pier capital corbel cornice at arch springline
            appendBox(center: SIMD3(px, springY, 0.0), size: SIMD3(pierW * 1.14, 0.28, W * 1.08), slot: 0)
        }

        // 2. Sweeping Semicircular Arch Spandrel Voussoir Slabs spanning each bay (Slot 0)
        let hz = W * 0.5
        for ai in 0..<nArches {
            let cx = -L * 0.5 + (Double(ai) + 0.5) * bayPitch
            // Build watertight arch spandrel as `archSegs` vertical trapezoidal wedge blocks from the circular intrados up to `deckBotY`!
            for s in 0..<archSegs {
                let a0 = .pi * (1.0 - Double(s) / Double(archSegs))
                let a1 = .pi * (1.0 - Double(s + 1) / Double(archSegs))
                let x0 = cx + archR * cos(a0)
                let y0 = springY + archR * sin(a0)
                let x1 = cx + archR * cos(a1)
                let y1 = springY + archR * sin(a1)

                let base = UInt32(positions.count)
                let pts: [SIMD3<Double>] = [
                    SIMD3(x0, y0,      -hz), SIMD3(x1, y1,      -hz), SIMD3(x1, deckBotY, -hz), SIMD3(x0, deckBotY, -hz),
                    SIMD3(x0, y0,       hz), SIMD3(x1, y1,       hz), SIMD3(x1, deckBotY,  hz), SIMD3(x0, deckBotY,  hz)
                ]
                for p in pts { positions.append(p) }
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
                    faceSlots.append(0); faceSmooth.append(false)
                }
            }
        }

        // 3. Continuous Crown Deck Slab, Cornice & Low Stone Parapet Walls (Slot 0)
        appendBox(center: SIMD3(0.0, deckBotY + deckThick * 0.5, 0.0), size: SIMD3(L + pierW, deckThick, W * 1.06), slot: 0)
        for sz in [-W * 0.48, W * 0.48] {
            appendBox(center: SIMD3(0.0, H + 0.34, sz), size: SIMD3(L + pierW, 0.68, 0.24), slot: 0)
        }

        // 4. Slot 1: Parallel Twin Steel Railway Tracks & Crosstie Sleepers atop Deck Y = H!
        let gauge = min(W * 0.42, 1.50)
        for rz in [-gauge * 0.5, gauge * 0.5] {
            appendBox(center: SIMD3(0.0, H + 0.08, rz), size: SIMD3(L + pierW, 0.12, 0.09), slot: 1)
        }
        let tieCount = max(12, Int((L / 0.72).rounded()))
        for ti in 0..<tieCount {
            let tx = -L * 0.5 + (Double(ti) + 0.5) * (L / Double(tieCount))
            appendBox(center: SIMD3(tx, H + 0.025, 0.0), size: SIMD3(0.22, 0.05, gauge * 1.38), slot: 1)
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
}
