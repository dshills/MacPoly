import Foundation
import simd
import PolyGeometry

// ============================================================================
// V5.8 Maritime & Steampunk Fantasy Generators
// Watertight, manifold Victorian Steampunk Airship & 3-Masted Renaissance Galleon
// ============================================================================

public enum MaritimeFantasyGenerators {

    /// Generates a watertight, manifold 3-slot Victorian Steampunk Dirigible Airship resting with gondola keel on Y = 0, nose facing +Z.
    /// - Slot 0: Fluted rigid dirigible envelope hull, 4 swept tail stabilizer fins, and underslung carved passenger gondola hull.
    /// - Slot 1: Brass nose mooring cone, structural envelope girth rings, dorsal cupola hatch, suspension struts, rear twin propulsion nacelles & 4-blade brass propellers.
    /// - Slot 2: Warm glowing passenger observation portholes along both sides of the gondola, bow searchlight lens & stern navigation beacon.
    public static func steampunkAirship(
        length: Double = 10.5,
        radius: Double = 2.05
    ) throws -> MeshHandle {
        let L = max(4.0, min(length, 32.0))
        let R = max(0.8, min(radius, 8.0))
        let halfL = L * 0.5
        // Gondola bottom sits at y = 0; envelope centerline sits at y = envY
        let gondolaH = R * 0.44
        let strutGap = R * 0.24
        let envY = gondolaH + strutGap + R

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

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
                faceCounts.append(4); faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: uvs); faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        func appendCylinder(p0: SIMD3<Double>, p1: SIMD3<Double>, r0: Double, r1: Double, sides: Int, slot: UInt32, smooth: Bool = true) {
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
                faceSlots.append(slot); faceSmooth.append(smooth)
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

        /// Closed lofted fuselage / envelope along Z with optional meridian ribbing.
        func appendZLoft(
            stations: [(z: Double, rx: Double, ry: Double, cy: Double)],
            sides: Int,
            fluteDepth: Double,
            fluteCount: Int,
            slot: UInt32,
            smooth: Bool
        ) {
            guard stations.count >= 2 else { return }
            let capStart = UInt32(positions.count)
            positions.append(SIMD3(0, stations.first!.cy, stations.first!.z))
            let capEnd = UInt32(positions.count)
            positions.append(SIMD3(0, stations.last!.cy, stations.last!.z))

            var rings: [UInt32] = []
            for st in stations {
                let rStart = UInt32(positions.count)
                rings.append(rStart)
                for s in 0..<sides {
                    let a = (Double(s) / Double(sides)) * 2.0 * .pi
                    let rib = 1.0 + fluteDepth * cos(a * Double(fluteCount))
                    let x = cos(a) * st.rx * rib
                    let y = st.cy + sin(a) * st.ry * rib
                    positions.append(SIMD3(x, y, st.z))
                }
            }
            for i in 0..<(stations.count - 1) {
                let r0 = rings[i]
                let r1 = rings[i + 1]
                let v0 = Float(i) / Float(stations.count - 1)
                let v1 = Float(i + 1) / Float(stations.count - 1)
                for s in 0..<sides {
                    let sn = (s + 1) % sides
                    let u0 = Float(s) / Float(sides)
                    let u1 = Float(s + 1) / Float(sides)
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [r0 + UInt32(s), r0 + UInt32(sn), r1 + UInt32(sn), r1 + UInt32(s)])
                    cornerUVs.append(contentsOf: [SIMD2(u0, v0), SIMD2(u1, v0), SIMD2(u1, v1), SIMD2(u0, v1)])
                    faceSlots.append(slot); faceSmooth.append(smooth)
                }
            }
            let firstR = rings[0]
            let lastR = rings[stations.count - 1]
            for s in 0..<sides {
                let sn = (s + 1) % sides
                faceCounts.append(3)
                faceIndices.append(contentsOf: [capStart, firstR + UInt32(sn), firstR + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(1,0), SIMD2(0,0)])
                faceSlots.append(slot); faceSmooth.append(false)

                faceCounts.append(3)
                faceIndices.append(contentsOf: [capEnd, lastR + UInt32(s), lastR + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(0,1), SIMD2(1,1)])
                faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        // 1. Ribbed Rigid Dirigible Envelope Hull (Slot 0) — teardrop aerodynamic Zeppelin profile
        let envStationsCount = 16
        var envStations: [(z: Double, rx: Double, ry: Double, cy: Double)] = []
        for i in 0...envStationsCount {
            let t = Double(i) / Double(envStationsCount) // 0 = stern (-halfL), 1 = nose (+halfL)
            let z = -halfL * 0.96 + t * (L * 0.92)
            // Classic Zeppelin teardrop: fuller slightly forward of center (t ~ 0.58)
            let u = 2.0 * t - 1.0
            let baseProfile = sqrt(max(0.012, 1.0 - u * u))
            let fullness = 0.88 + 0.20 * t
            let rad = max(R * 0.08, R * baseProfile * fullness)
            envStations.append((z: z, rx: rad * 0.96, ry: rad, cy: envY))
        }
        appendZLoft(stations: envStations, sides: 24, fluteDepth: 0.028, fluteCount: 12, slot: 0, smooth: true)

        // 2. Brass Nose Mooring Cone & Stern Tail Cap (Slot 1)
        appendCylinder(
            p0: SIMD3(0, envY, halfL * 0.44),
            p1: SIMD3(0, envY, halfL * 0.54),
            r0: R * 0.20, r1: R * 0.035, sides: 16, slot: 1
        )
        appendCylinder(
            p0: SIMD3(0, envY, halfL * 0.53),
            p1: SIMD3(0, envY, halfL * 0.60),
            r0: R * 0.04, r1: R * 0.012, sides: 12, slot: 1
        )
        // Brass structural girth bands hugging envelope
        for frac in [-0.30, -0.10, 0.12, 0.30] {
            let zPos = frac * L
            let t = (zPos + halfL * 0.96) / (L * 0.92)
            let u = 2.0 * t - 1.0
            let rad = R * sqrt(max(0.05, 1.0 - u * u)) * (0.88 + 0.20 * t)
            appendCylinder(
                p0: SIMD3(0, envY, zPos - L * 0.008),
                p1: SIMD3(0, envY, zPos + L * 0.008),
                r0: rad * 1.015, r1: rad * 1.015, sides: 24, slot: 1
            )
        }
        // Dorsal observation cupola hatch on top of envelope
        appendCylinder(
            p0: SIMD3(0, envY + R * 0.92, L * 0.04),
            p1: SIMD3(0, envY + R * 1.08, L * 0.04),
            r0: R * 0.22, r1: R * 0.17, sides: 16, slot: 1
        )

        // 3. Four Swept Tail Stabilizer Fins (Slot 0) with Brass Edge Spars (Slot 1)
        let finZ0 = -halfL * 0.88
        let finZ1 = -halfL * 0.52
        let finLen = finZ1 - finZ0
        let finMidZ = (finZ0 + finZ1) * 0.5
        let finSpan = R * 0.96
        // Dorsal & ventral vertical fins
        appendBox(center: SIMD3(0, envY + R * 0.68, finMidZ), size: SIMD3(R * 0.055, finSpan * 0.88, finLen), slot: 0)
        appendBox(center: SIMD3(0, envY - R * 0.62, finMidZ), size: SIMD3(R * 0.055, finSpan * 0.72, finLen * 0.92), slot: 0)
        // Port & starboard horizontal stabilizer fins
        appendBox(center: SIMD3(-R * 0.72, envY, finMidZ), size: SIMD3(finSpan * 0.90, R * 0.055, finLen), slot: 0)
        appendBox(center: SIMD3( R * 0.72, envY, finMidZ), size: SIMD3(finSpan * 0.90, R * 0.055, finLen), slot: 0)
        // Brass leading edge struts on fins
        appendCylinder(p0: SIMD3(0, envY + R * 0.45, finZ1), p1: SIMD3(0, envY + R * 1.12, finZ0 + finLen * 0.25), r0: R * 0.03, r1: R * 0.025, sides: 8, slot: 1)
        appendCylinder(p0: SIMD3(-R * 0.45, envY, finZ1), p1: SIMD3(-R * 1.15, envY, finZ0 + finLen * 0.25), r0: R * 0.03, r1: R * 0.025, sides: 8, slot: 1)
        appendCylinder(p0: SIMD3( R * 0.45, envY, finZ1), p1: SIMD3( R * 1.15, envY, finZ0 + finLen * 0.25), r0: R * 0.03, r1: R * 0.025, sides: 8, slot: 1)

        // 4. Underslung Boat-Shaped Passenger Gondola Cabin (Slot 0, keel resting at Y = 0)
        let gHalfL = L * 0.24
        let gW = R * 0.34
        let gCy = gondolaH * 0.52
        let gondolaStations: [(z: Double, rx: Double, ry: Double, cy: Double)] = [
            (z: -gHalfL,        rx: gW * 0.14, ry: gondolaH * 0.22, cy: gCy + gondolaH * 0.14),
            (z: -gHalfL * 0.75, rx: gW * 0.78, ry: gondolaH * 0.46, cy: gCy + gondolaH * 0.04),
            (z: -gHalfL * 0.30, rx: gW,        ry: gondolaH * 0.50, cy: gCy),
            (z:  gHalfL * 0.38, rx: gW * 0.96, ry: gondolaH * 0.50, cy: gCy),
            (z:  gHalfL * 0.78, rx: gW * 0.68, ry: gondolaH * 0.44, cy: gCy + gondolaH * 0.04),
            (z:  gHalfL,        rx: gW * 0.16, ry: gondolaH * 0.20, cy: gCy + gondolaH * 0.14),
        ]
        appendZLoft(stations: gondolaStations, sides: 16, fluteDepth: 0.0, fluteCount: 1, slot: 0, smooth: false)
        // Brass keel rail along bottom of gondola (sits at y = 0)
        appendBox(center: SIMD3(0, gondolaH * 0.05, 0), size: SIMD3(gW * 0.24, gondolaH * 0.10, gHalfL * 1.45), slot: 1)
        // Brass roof gallery deck on gondola
        appendBox(center: SIMD3(0, gondolaH * 1.02, 0), size: SIMD3(gW * 1.38, gondolaH * 0.08, gHalfL * 1.35), slot: 1)

        // 5. Eight Diagonal Brass Suspension Struts Linking Gondola to Envelope (Slot 1)
        for zSign in [-1.0, 1.0] {
            for zOff in [gHalfL * 0.25, gHalfL * 0.68] {
                let z = zSign * zOff
                for xSign in [-1.0, 1.0] {
                    appendCylinder(
                        p0: SIMD3(xSign * gW * 0.62, gondolaH * 0.96, z),
                        p1: SIMD3(xSign * R * 0.52, envY - R * 0.72, z * 1.15),
                        r0: R * 0.028, r1: R * 0.024, sides: 8, slot: 1
                    )
                }
            }
        }

        // 6. Twin Outrigger Brass Engine Nacelles & 4-Blade Propellers (Slot 1)
        for xSign in [-1.0, 1.0] {
            let nx = xSign * (gW + R * 0.46)
            let ny = gondolaH * 0.72
            let nz = -gHalfL * 0.45
            // Outrigger boom arm
            appendCylinder(
                p0: SIMD3(xSign * gW * 0.85, ny, nz),
                p1: SIMD3(nx, ny, nz),
                r0: R * 0.036, r1: R * 0.032, sides: 8, slot: 1
            )
            // Engine cowling pod
            appendCylinder(
                p0: SIMD3(nx, ny, nz - R * 0.28),
                p1: SIMD3(nx, ny, nz + R * 0.24),
                r0: R * 0.14, r1: R * 0.11, sides: 14, slot: 1
            )
            // 4-blade brass propeller at rear of pod
            let propZ = nz - R * 0.31
            appendCylinder(p0: SIMD3(nx, ny, propZ - R * 0.05), p1: SIMD3(nx, ny, nz - R * 0.24), r0: R * 0.045, r1: R * 0.05, sides: 10, slot: 1)
            appendBox(center: SIMD3(nx, ny, propZ), size: SIMD3(R * 0.66, R * 0.085, R * 0.025), slot: 1)
            appendBox(center: SIMD3(nx, ny, propZ), size: SIMD3(R * 0.085, R * 0.66, R * 0.025), slot: 1)
        }

        // 7. Glowing Cabin Portholes, Bow Searchlight & Stern Beacon (Slot 2)
        for i in 0..<5 {
            let z = (-0.58 + Double(i) * 0.29) * gHalfL
            for xSign in [-1.0, 1.0] {
                // Brass porthole bezel + glowing amber glass disc
                let px = xSign * (gW * 0.94)
                let py = gondolaH * 0.56
                appendCylinder(p0: SIMD3(px - xSign * 0.04, py, z), p1: SIMD3(px + xSign * 0.03, py, z), r0: gondolaH * 0.18, r1: gondolaH * 0.18, sides: 12, slot: 1)
                appendCylinder(p0: SIMD3(px, py, z), p1: SIMD3(px + xSign * 0.045, py, z), r0: gondolaH * 0.13, r1: gondolaH * 0.12, sides: 12, slot: 2)
            }
        }
        // Bow bridge searchlight lantern
        appendCylinder(p0: SIMD3(0, gondolaH * 0.58, gHalfL * 0.82), p1: SIMD3(0, gondolaH * 0.58, gHalfL * 0.98), r0: gondolaH * 0.16, r1: gondolaH * 0.19, sides: 12, slot: 1)
        appendCylinder(p0: SIMD3(0, gondolaH * 0.58, gHalfL * 0.96), p1: SIMD3(0, gondolaH * 0.58, gHalfL * 1.01), r0: gondolaH * 0.14, r1: gondolaH * 0.12, sides: 12, slot: 2)
        // Stern navigation beacon
        appendCylinder(p0: SIMD3(0, envY + R * 0.98, finZ0 + finLen * 0.12), p1: SIMD3(0, envY + R * 1.12, finZ0 + finLen * 0.12), r0: R * 0.06, r1: R * 0.06, sides: 10, slot: 2)

        var mesh = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get().mesh
        mesh = try mesh.recalculateNormals(outward: true).get().mesh
        let faceIDs = mesh.faces.map(\.id)
        for slotIdx in UInt32(0)...UInt32(2) {
            let matching = zip(faceIDs, faceSlots).compactMap { $0.1 == slotIdx ? $0.0 : nil }
            if !matching.isEmpty {
                mesh = try mesh.setFaceAttributes(faceIDs: matching, materialSlot: slotIdx).get().mesh
            }
        }
        let smoothIDs = zip(faceIDs, faceSmooth).compactMap { $0.1 ? $0.0 : nil }
        if !smoothIDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh
        }
        return mesh
    }

    /// Generates a watertight, manifold 3-slot 3-Masted Renaissance Treasure Galleon resting on Y = 0, bow facing +Z.
    /// - Slot 0: Flared timber hull with cutwater bow, sweeping waist, tiered stern quarterdeck & poop castle, bowsprit, 3 masts, crow's nests & yardarms.
    /// - Slot 1: 6 billowing thick watertight curved canvas square-rigged sails & bowsprit staysail.
    /// - Slot 2: Gilded bow figurehead, ornate carved stern transom gallery railings, glowing stern captain's lantern & masthead pennants.
    public static func medievalGalleon(
        length: Double = 11.0,
        width: Double = 3.2,
        height: Double = 9.5
    ) throws -> MeshHandle {
        let L = max(5.0, min(length, 32.0))
        let W = max(1.6, min(width, 10.0))
        let H = max(4.5, min(height, 26.0))
        let halfL = L * 0.5
        let halfW = W * 0.5
        let hullH = H * 0.22

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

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
                faceCounts.append(4); faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: uvs); faceSlots.append(slot); faceSmooth.append(false)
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

        /// Watertight thick billowing square-rigged sail sheet curving forward (+Z) in the wind.
        func appendBillowingSail(
            centerZ: Double,
            topY: Double,
            bottomY: Double,
            topHalfW: Double,
            bottomHalfW: Double,
            bellyDepth: Double,
            thickness: Double,
            slot: UInt32
        ) {
            let cols = 8
            let rows = 6
            let frontBase = UInt32(positions.count)
            for r in 0...rows {
                let v = Double(r) / Double(rows) // 0 = bottom, 1 = top
                let y = bottomY + v * (topY - bottomY)
                let hw = bottomHalfW + v * (topHalfW - bottomHalfW)
                let bellyV = sin(v * .pi)
                for c in 0...cols {
                    let u = Double(c) / Double(cols) // 0 = -X, 1 = +X
                    let x = (u * 2.0 - 1.0) * hw
                    let bellyU = 0.35 + 0.65 * sin(u * .pi)
                    let z = centerZ + bellyDepth * bellyV * bellyU + thickness * 0.5
                    positions.append(SIMD3(x, y, z))
                }
            }
            let backBase = UInt32(positions.count)
            for r in 0...rows {
                let v = Double(r) / Double(rows)
                let y = bottomY + v * (topY - bottomY)
                let hw = bottomHalfW + v * (topHalfW - bottomHalfW)
                let bellyV = sin(v * .pi)
                for c in 0...cols {
                    let u = Double(c) / Double(cols)
                    let x = (u * 2.0 - 1.0) * hw
                    let bellyU = 0.35 + 0.65 * sin(u * .pi)
                    let z = centerZ + bellyDepth * bellyV * bellyU - thickness * 0.5
                    positions.append(SIMD3(x, y, z))
                }
            }
            let stride = UInt32(cols + 1)
            // Front (+Z) & Back (-Z) faces
            for r in 0..<rows {
                for c in 0..<cols {
                    let i00 = UInt32(r) * stride + UInt32(c)
                    let i10 = i00 + 1
                    let i11 = i00 + stride + 1
                    let i01 = i00 + stride
                    let u0 = Float(c) / Float(cols), u1 = Float(c + 1) / Float(cols)
                    let v0 = Float(r) / Float(rows), v1 = Float(r + 1) / Float(rows)
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [frontBase + i00, frontBase + i10, frontBase + i11, frontBase + i01])
                    cornerUVs.append(contentsOf: [SIMD2(u0,v0), SIMD2(u1,v0), SIMD2(u1,v1), SIMD2(u0,v1)])
                    faceSlots.append(slot); faceSmooth.append(true)

                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [backBase + i00, backBase + i01, backBase + i11, backBase + i10])
                    cornerUVs.append(contentsOf: [SIMD2(u0,v0), SIMD2(u0,v1), SIMD2(u1,v1), SIMD2(u1,v0)])
                    faceSlots.append(slot); faceSmooth.append(true)
                }
            }
            // Perimeter watertight edge strips (bottom, top, left, right)
            for c in 0..<cols {
                let b0 = UInt32(c), b1 = UInt32(c + 1)
                faceCounts.append(4)
                faceIndices.append(contentsOf: [frontBase + b0, backBase + b0, backBase + b1, frontBase + b1])
                cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(0,1), SIMD2(1,1), SIMD2(1,0)])
                faceSlots.append(slot); faceSmooth.append(false)

                let t0 = UInt32(rows) * stride + UInt32(c), t1 = t0 + 1
                faceCounts.append(4)
                faceIndices.append(contentsOf: [frontBase + t0, frontBase + t1, backBase + t1, backBase + t0])
                cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
                faceSlots.append(slot); faceSmooth.append(false)
            }
            for r in 0..<rows {
                let l0 = UInt32(r) * stride, l1 = l0 + stride
                faceCounts.append(4)
                faceIndices.append(contentsOf: [frontBase + l0, frontBase + l1, backBase + l1, backBase + l0])
                cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
                faceSlots.append(slot); faceSmooth.append(false)

                let r0 = UInt32(r) * stride + UInt32(cols), r1 = r0 + stride
                faceCounts.append(4)
                faceIndices.append(contentsOf: [frontBase + r0, backBase + r0, backBase + r1, frontBase + r1])
                cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(0,1), SIMD2(1,1), SIMD2(1,0)])
                faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        // 1. Flared Renaissance Galleon Timber Hull (Slot 0) — 8 longitudinal cross-section stations, closed manifold loft!
        // Cross-section profile (8 verts per station, CCW looking from +Z):
        // 0: keel bottom, 1: starboard bilge, 2: starboard tumblehome belly, 3: starboard gunwale,
        // 4: deck center, 5: port gunwale, 6: port tumblehome belly, 7: port bilge
        let hullStations: [(z: Double, wKeel: Double, wBelly: Double, wGunwale: Double, yDeck: Double)] = [
            (z: -halfL * 0.96, wKeel: halfW * 0.24, wBelly: halfW * 0.72, wGunwale: halfW * 0.56, yDeck: hullH * 1.48), // stern transom
            (z: -halfL * 0.65, wKeel: halfW * 0.36, wBelly: halfW * 0.92, wGunwale: halfW * 0.78, yDeck: hullH * 1.24), // quarterdeck
            (z: -halfL * 0.25, wKeel: halfW * 0.44, wBelly: halfW * 1.00, wGunwale: halfW * 0.88, yDeck: hullH * 0.96), // aft waist
            (z:  halfL * 0.15, wKeel: halfW * 0.42, wBelly: halfW * 0.98, wGunwale: halfW * 0.86, yDeck: hullH * 0.94), // mid waist
            (z:  halfL * 0.52, wKeel: halfW * 0.30, wBelly: halfW * 0.80, wGunwale: halfW * 0.74, yDeck: hullH * 1.08), // forecastle
            (z:  halfL * 0.80, wKeel: halfW * 0.14, wBelly: halfW * 0.42, wGunwale: halfW * 0.44, yDeck: hullH * 1.18), // bow flare
            (z:  halfL * 0.98, wKeel: halfW * 0.03, wBelly: halfW * 0.08, wGunwale: halfW * 0.10, yDeck: hullH * 1.26), // sharp cutwater bow
        ]
        let secSides = 8
        let sternCap = UInt32(positions.count)
        positions.append(SIMD3(0, hullH * 0.68, hullStations.first!.z))
        let bowCap = UInt32(positions.count)
        positions.append(SIMD3(0, hullH * 0.65, hullStations.last!.z))
        var hullRings: [UInt32] = []
        for st in hullStations {
            let base = UInt32(positions.count)
            hullRings.append(base)
            let pts: [SIMD3<Double>] = [
                SIMD3( 0.0,         0.0,            st.z),
                SIMD3( st.wKeel,    st.yDeck * 0.18, st.z),
                SIMD3( st.wBelly,   st.yDeck * 0.58, st.z),
                SIMD3( st.wGunwale, st.yDeck,        st.z),
                SIMD3( 0.0,         st.yDeck * 0.95, st.z),
                SIMD3(-st.wGunwale, st.yDeck,        st.z),
                SIMD3(-st.wBelly,   st.yDeck * 0.58, st.z),
                SIMD3(-st.wKeel,    st.yDeck * 0.18, st.z),
            ]
            for p in pts { positions.append(p) }
        }
        for i in 0..<(hullStations.count - 1) {
            let r0 = hullRings[i], r1 = hullRings[i + 1]
            let v0 = Float(i) / Float(hullStations.count - 1)
            let v1 = Float(i + 1) / Float(hullStations.count - 1)
            for s in 0..<secSides {
                let sn = (s + 1) % secSides
                let u0 = Float(s) / Float(secSides)
                let u1 = Float(s + 1) / Float(secSides)
                faceCounts.append(4)
                faceIndices.append(contentsOf: [r0 + UInt32(s), r0 + UInt32(sn), r1 + UInt32(sn), r1 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(u0,v0), SIMD2(u1,v0), SIMD2(u1,v1), SIMD2(u0,v1)])
                faceSlots.append(0); faceSmooth.append(s != 3 && s != 4)
            }
        }
        for s in 0..<secSides {
            let sn = (s + 1) % secSides
            faceCounts.append(3)
            faceIndices.append(contentsOf: [sternCap, hullRings[0] + UInt32(sn), hullRings[0] + UInt32(s)])
            cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(1,0), SIMD2(0,0)])
            faceSlots.append(0); faceSmooth.append(false)

            faceCounts.append(3)
            faceIndices.append(contentsOf: [bowCap, hullRings.last! + UInt32(s), hullRings.last! + UInt32(sn)])
            cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(0,1), SIMD2(1,1)])
            faceSlots.append(0); faceSmooth.append(false)
        }

        // Tiered Stern Poop Castle & Forecastle Superstructure (Slot 0)
        appendBox(center: SIMD3(0, hullH * 1.56, -halfL * 0.78), size: SIMD3(W * 0.62, hullH * 0.42, L * 0.22), slot: 0)
        appendBox(center: SIMD3(0, hullH * 1.18, halfL * 0.62), size: SIMD3(W * 0.56, hullH * 0.24, L * 0.18), slot: 0)
        // Raised bulwark side rails along waist
        for xSign in [-1.0, 1.0] {
            appendBox(center: SIMD3(xSign * halfW * 0.84, hullH * 1.06, -halfL * 0.04), size: SIMD3(W * 0.05, hullH * 0.22, L * 0.44), slot: 0)
            // Gilded side rubbing strake & gun-port trim (Slot 2)
            appendBox(center: SIMD3(xSign * halfW * 0.96, hullH * 0.68, -halfL * 0.05), size: SIMD3(W * 0.035, hullH * 0.06, L * 0.58), slot: 2)
        }

        // Ornate Gilded Stern Gallery Trim, Captain's Lantern & Bow Figurehead (Slot 2)
        appendBox(center: SIMD3(0, hullH * 1.38, -halfL * 0.97), size: SIMD3(W * 0.64, hullH * 0.18, L * 0.035), slot: 2)
        appendBox(center: SIMD3(0, hullH * 1.79, -halfL * 0.88), size: SIMD3(W * 0.64, hullH * 0.06, L * 0.04), slot: 2)
        // Glowing gilded stern captain's lantern atop taffrail
        appendCylinder(p0: SIMD3(0, hullH * 1.78, -halfL * 0.90), p1: SIMD3(0, hullH * 2.12, -halfL * 0.94), r0: W * 0.075, r1: W * 0.095, sides: 8, slot: 2)
        // Gilded bow figurehead scroll beneath bowsprit
        appendCylinder(p0: SIMD3(0, hullH * 1.05, halfL * 0.92), p1: SIMD3(0, hullH * 1.38, halfL * 1.14), r0: W * 0.08, r1: W * 0.04, sides: 10, slot: 2)

        // 2. Angled Bowsprit Spar (Slot 0) + Spritsail (Slot 1)
        let bs0 = SIMD3(0, hullH * 1.24, halfL * 0.78)
        let bs1 = SIMD3(0, hullH * 1.92, halfL * 1.48)
        appendCylinder(p0: bs0, p1: bs1, r0: W * 0.065, r1: W * 0.025, sides: 10, slot: 0)
        // Spritsail yardarm & billowing sail under bowsprit
        appendCylinder(p0: SIMD3(-W * 0.42, hullH * 1.62, halfL * 1.18), p1: SIMD3(W * 0.42, hullH * 1.62, halfL * 1.18), r0: W * 0.024, r1: W * 0.024, sides: 8, slot: 0)
        appendBillowingSail(
            centerZ: halfL * 1.18,
            topY: hullH * 1.60,
            bottomY: hullH * 0.92,
            topHalfW: W * 0.36,
            bottomHalfW: W * 0.30,
            bellyDepth: L * 0.032,
            thickness: 0.035,
            slot: 1
        )

        // 3. Three Tall Tapered Masts, Crow's Nests, Yardarms & 5 Billowing Square-Rigged Sails!
        let mastSpecs: [(z: Double, baseY: Double, topY: Double, rBase: Double, sailW: Double, hasTopSail: Bool)] = [
            (z:  halfL * 0.46, baseY: hullH * 1.10, topY: H * 0.86, rBase: W * 0.062, sailW: W * 0.78, hasTopSail: true),  // Foremast
            (z: -halfL * 0.04, baseY: hullH * 0.92, topY: H * 1.00, rBase: W * 0.074, sailW: W * 0.98, hasTopSail: true),  // Mainmast (tallest!)
            (z: -halfL * 0.58, baseY: hullH * 1.38, topY: H * 0.80, rBase: W * 0.052, sailW: W * 0.64, hasTopSail: false), // Mizzenmast
        ]
        for m in mastSpecs {
            // Mast spar (Slot 0)
            appendCylinder(p0: SIMD3(0, m.baseY, m.z), p1: SIMD3(0, m.topY, m.z), r0: m.rBase, r1: m.rBase * 0.36, sides: 12, slot: 0)
            // Crow's nest fighting top platform (Slot 0)
            let nestY = m.baseY + (m.topY - m.baseY) * 0.56
            appendCylinder(p0: SIMD3(0, nestY - 0.06, m.z), p1: SIMD3(0, nestY + 0.14, m.z), r0: m.rBase * 2.2, r1: m.rBase * 2.6, sides: 12, slot: 0)
            // Gilded masthead pennant finial (Slot 2)
            appendCylinder(p0: SIMD3(0, m.topY, m.z), p1: SIMD3(0, m.topY + H * 0.05, m.z), r0: m.rBase * 0.45, r1: m.rBase * 0.10, sides: 8, slot: 2)
            appendBox(center: SIMD3(0, m.topY + H * 0.025, m.z - L * 0.045), size: SIMD3(0.03, H * 0.028, L * 0.09), slot: 2)

            // Lower course yardarm & billowing square sail
            let yLowTop = m.baseY + (m.topY - m.baseY) * 0.50
            let yLowBot = m.baseY + (m.topY - m.baseY) * 0.12
            appendCylinder(
                p0: SIMD3(-m.sailW * 1.08, yLowTop, m.z + m.rBase * 1.2),
                p1: SIMD3( m.sailW * 1.08, yLowTop, m.z + m.rBase * 1.2),
                r0: m.rBase * 0.36, r1: m.rBase * 0.36, sides: 8, slot: 0
            )
            appendBillowingSail(
                centerZ: m.z + m.rBase * 1.35,
                topY: yLowTop - 0.04,
                bottomY: yLowBot,
                topHalfW: m.sailW * 0.94,
                bottomHalfW: m.sailW * 0.88,
                bellyDepth: L * 0.052,
                thickness: 0.042,
                slot: 1
            )

            // Upper topsail yardarm & billowing topsail
            if m.hasTopSail {
                let yUpTop = m.baseY + (m.topY - m.baseY) * 0.88
                let yUpBot = nestY + 0.22
                let topW = m.sailW * 0.72
                appendCylinder(
                    p0: SIMD3(-topW * 1.08, yUpTop, m.z + m.rBase * 1.1),
                    p1: SIMD3( topW * 1.08, yUpTop, m.z + m.rBase * 1.1),
                    r0: m.rBase * 0.28, r1: m.rBase * 0.28, sides: 8, slot: 0
                )
                appendBillowingSail(
                    centerZ: m.z + m.rBase * 1.22,
                    topY: yUpTop - 0.04,
                    bottomY: yUpBot,
                    topHalfW: topW * 0.90,
                    bottomHalfW: topW * 1.02,
                    bellyDepth: L * 0.042,
                    thickness: 0.038,
                    slot: 1
                )
            }
        }

        var mesh = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get().mesh
        mesh = try mesh.recalculateNormals(outward: true).get().mesh
        let faceIDs = mesh.faces.map(\.id)
        for slotIdx in UInt32(0)...UInt32(2) {
            let matching = zip(faceIDs, faceSlots).compactMap { $0.1 == slotIdx ? $0.0 : nil }
            if !matching.isEmpty {
                mesh = try mesh.setFaceAttributes(faceIDs: matching, materialSlot: slotIdx).get().mesh
            }
        }
        let smoothIDs = zip(faceIDs, faceSmooth).compactMap { $0.1 ? $0.0 : nil }
        if !smoothIDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh
        }
        return mesh
    }
}
