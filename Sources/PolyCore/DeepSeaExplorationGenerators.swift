import Foundation
import simd
import PolyGeometry

// ============================================================================
// V5.2 Deep-Sea & Abyssal Exploration Generators
// Watertight, manifold Deep-Sea Research Submersible & Bioluminescent Coral Reef
// ============================================================================

public enum DeepSeaExplorationGenerators {

    /// Generates a watertight, manifold 3-slot Deep-Sea Research Submersible (Alvin / Nautilus style) resting on landing skids at Y = 0, facing +Z.
    /// - Slot 0: Pressure-hull sphere, bolted equatorial flange, streamlined aft nacelle, Kort propeller nozzle & blades, conning tower, diving planes, titanium skids & articulated robotic claw arms.
    /// - Slot 1: Thick hemispherical acrylic observation viewport dome, flank porthole glass & bolted collar rings.
    /// - Slot 2: Twin high-intensity halogen floodlight emitters & warm cabin instrumentation console glow inside the viewport.
    public static func bathysphereSubmersible(
        radius: Double = 1.15,
        length: Double = 4.2,
        segments: Int = 28
    ) throws -> MeshHandle {
        let R = max(0.5, min(radius, 5.0))
        let L = max(R * 2.2, min(length, 20.0))
        let segs = max(16, min(segments, 48))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        func appendBox(center: SIMD3<Double>, size: SIMD3<Double>, rotZ: Double = 0.0, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let base = UInt32(positions.count)
            let c = cos(rotZ), s = sin(rotZ)
            let pts: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
            for p in pts {
                positions.append(center + SIMD3(p.x * c - p.y * s, p.x * s + p.y * c, p.z))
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

        func appendSphere(center: SIMD3<Double>, rx: Double, ry: Double, rz: Double, rings: Int, sectors: Int, slot: UInt32) {
            let topIdx = UInt32(positions.count); positions.append(center + SIMD3(0, ry, 0))
            let botIdx = UInt32(positions.count); positions.append(center + SIMD3(0, -ry, 0))
            var ringStarts: [UInt32] = []
            for r in 1..<rings {
                let phi = (Double(r) / Double(rings)) * .pi
                let sp = sin(phi), cp = cos(phi)
                ringStarts.append(UInt32(positions.count))
                for s in 0..<sectors {
                    let th = (Double(s) / Double(sectors)) * 2.0 * .pi
                    positions.append(center + SIMD3(cos(th) * sp * rx, cp * ry, sin(th) * sp * rz))
                }
            }
            for s in 0..<sectors {
                let sn = (s + 1) % sectors
                faceCounts.append(3); faceIndices.append(contentsOf: [topIdx, ringStarts[0] + UInt32(sn), ringStarts[0] + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,1), SIMD2(1,0.8), SIMD2(0,0.8)])
                faceSlots.append(slot); faceSmooth.append(true)
            }
            for r in 0..<(ringStarts.count - 1) {
                let r0 = ringStarts[r], r1 = ringStarts[r + 1]
                for s in 0..<sectors {
                    let sn = (s + 1) % sectors
                    faceCounts.append(4); faceIndices.append(contentsOf: [r0 + UInt32(s), r0 + UInt32(sn), r1 + UInt32(sn), r1 + UInt32(s)])
                    cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
                    faceSlots.append(slot); faceSmooth.append(true)
                }
            }
            let lastR = ringStarts[ringStarts.count - 1]
            for s in 0..<sectors {
                let sn = (s + 1) % sectors
                faceCounts.append(3); faceIndices.append(contentsOf: [botIdx, lastR + UInt32(s), lastR + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0), SIMD2(0,0.2), SIMD2(1,0.2)])
                faceSlots.append(slot); faceSmooth.append(true)
            }
        }

        let hullCenterY = R * 1.24
        let hullCenterZ = L * 0.14
        let hullCenter = SIMD3<Double>(0, hullCenterY, hullCenterZ)

        // --- Slot 0: Primary Spherical Pressure Hull + Aft Hydrodynamic Nacelle ---
        appendSphere(center: hullCenter, rx: R, ry: R * 0.96, rz: R * 1.04, rings: 16, sectors: segs, slot: 0)
        // Heavy bolted equatorial titanium flange band
        appendCylinder(
            p0: SIMD3(0, hullCenterY - R * 0.08, hullCenterZ),
            p1: SIMD3(0, hullCenterY + R * 0.08, hullCenterZ),
            r0: R * 1.05, r1: R * 1.05, sides: segs, slot: 0
        )
        // Aft hydrodynamic equipment fuselage fairing (lofted tapered cylinders toward stern)
        let sternZ = hullCenterZ - L * 0.72
        let aftSections: [(Double, Double)] = [
            (hullCenterZ - R * 0.35, R * 0.88),
            (hullCenterZ - L * 0.28, R * 0.76),
            (hullCenterZ - L * 0.48, R * 0.54),
            (hullCenterZ - L * 0.64, R * 0.30),
            (sternZ, R * 0.14)
        ]
        for i in 0..<(aftSections.count - 1) {
            appendCylinder(
                p0: SIMD3(0, hullCenterY, aftSections[i].0),
                p1: SIMD3(0, hullCenterY, aftSections[i+1].0),
                r0: aftSections[i].1, r1: aftSections[i+1].1, sides: segs, slot: 0
            )
        }
        // Twin side ballast buoyancy tanks flanking the aft fairing
        for sx in [-1.0, 1.0] {
            let tx = sx * R * 0.76
            let ty = hullCenterY - R * 0.14
            appendCylinder(p0: SIMD3(tx, ty, hullCenterZ - L * 0.44), p1: SIMD3(tx, ty, hullCenterZ - R * 0.10), r0: R * 0.24, r1: R * 0.28, sides: 16, slot: 0)
            appendSphere(center: SIMD3(tx, ty, hullCenterZ - R * 0.10), rx: R * 0.28, ry: R * 0.28, rz: R * 0.24, rings: 8, sectors: 14, slot: 0)
            appendSphere(center: SIMD3(tx, ty, hullCenterZ - L * 0.44), rx: R * 0.24, ry: R * 0.24, rz: R * 0.20, rings: 8, sectors: 14, slot: 0)
        }

        // Dorsal Conning Tower Hatch Cupola & Telemetry Antenna Mast
        let towerZ = hullCenterZ - R * 0.15
        appendCylinder(p0: SIMD3(0, hullCenterY + R * 0.75, towerZ), p1: SIMD3(0, hullCenterY + R * 1.38, towerZ), r0: R * 0.42, r1: R * 0.36, sides: 20, slot: 0)
        appendCylinder(p0: SIMD3(0, hullCenterY + R * 1.38, towerZ), p1: SIMD3(0, hullCenterY + R * 1.48, towerZ), r0: R * 0.40, r1: R * 0.38, sides: 20, slot: 0)
        // Hatch wheel & sonar mast
        appendCylinder(p0: SIMD3(0, hullCenterY + R * 1.48, towerZ - R * 0.15), p1: SIMD3(0, hullCenterY + R * 2.08, towerZ - R * 0.22), r0: 0.032, r1: 0.018, sides: 10, slot: 0)
        appendSphere(center: SIMD3(0, hullCenterY + R * 2.10, towerZ - R * 0.22), rx: 0.06, ry: 0.06, rz: 0.06, rings: 8, sectors: 10, slot: 2)

        // Stern Shrouded Kort Nozzle Ring, Stabilizer Fins & 4-Blade Thruster Propeller
        let propZ = sternZ - R * 0.14
        appendCylinder(p0: SIMD3(0, hullCenterY, sternZ + 0.05), p1: SIMD3(0, hullCenterY, propZ - 0.10), r0: R * 0.11, r1: R * 0.07, sides: 14, slot: 0)
        // Dorsal & ventral tail fins + horizontal diving planes
        appendBox(center: SIMD3(0, hullCenterY + R * 0.46, sternZ + R * 0.38), size: SIMD3(R * 0.07, R * 0.68, R * 0.56), slot: 0)
        appendBox(center: SIMD3(0, hullCenterY - R * 0.36, sternZ + R * 0.38), size: SIMD3(R * 0.07, R * 0.50, R * 0.48), slot: 0)
        appendBox(center: SIMD3(0, hullCenterY, sternZ + R * 0.42), size: SIMD3(R * 1.42, R * 0.07, R * 0.42), slot: 0)
        // 4 Propeller blades
        for b in 0..<4 {
            let ang = Double(b) * (.pi * 0.5)
            let bx = cos(ang) * R * 0.24
            let by = sin(ang) * R * 0.24
            appendBox(center: SIMD3(bx, hullCenterY + by, propZ), size: SIMD3(R * 0.36, R * 0.11, R * 0.04), rotZ: ang + 0.35, slot: 0)
        }

        // Heavy Titanium Landing Skids resting cleanly at Y = 0
        let skidX = R * 0.72
        let skidH = R * 0.10
        let skidLen = L * 0.68
        let skidCenterZ = hullCenterZ - L * 0.14
        for sx in [-1.0, 1.0] {
            let x = sx * skidX
            appendBox(center: SIMD3(x, skidH * 0.5, skidCenterZ), size: SIMD3(R * 0.14, skidH, skidLen), slot: 0)
            // Front & rear angled support struts connecting skid to pressure hull
            appendCylinder(p0: SIMD3(x, skidH, skidCenterZ + skidLen * 0.34), p1: SIMD3(sx * R * 0.55, hullCenterY - R * 0.55, hullCenterZ + R * 0.20), r0: R * 0.055, r1: R * 0.055, sides: 10, slot: 0)
            appendCylinder(p0: SIMD3(x, skidH, skidCenterZ - skidLen * 0.32), p1: SIMD3(sx * R * 0.52, hullCenterY - R * 0.52, hullCenterZ - L * 0.34), r0: R * 0.055, r1: R * 0.055, sides: 10, slot: 0)
        }
        // Crossbar between skids
        appendCylinder(p0: SIMD3(-skidX, skidH * 0.85, skidCenterZ + skidLen * 0.38), p1: SIMD3(skidX, skidH * 0.85, skidCenterZ + skidLen * 0.38), r0: R * 0.042, r1: R * 0.042, sides: 10, slot: 0)

        // Twin Articulated Hydraulic Specimen Manipulator Arms with Pincer Claws!
        for sx in [-1.0, 1.0] {
            let shoulder = SIMD3(sx * R * 0.66, hullCenterY - R * 0.44, hullCenterZ + R * 0.56)
            let elbow = SIMD3(sx * R * 0.84, hullCenterY - R * 0.64, hullCenterZ + R * 1.18)
            let wrist = SIMD3(sx * R * 0.46, hullCenterY - R * 0.56, hullCenterZ + R * 1.72)
            appendCylinder(p0: shoulder, p1: elbow, r0: R * 0.068, r1: R * 0.055, sides: 10, slot: 0)
            appendSphere(center: elbow, rx: R * 0.075, ry: R * 0.075, rz: R * 0.075, rings: 8, sectors: 10, slot: 0)
            appendCylinder(p0: elbow, p1: wrist, r0: R * 0.052, r1: R * 0.042, sides: 10, slot: 0)
            appendSphere(center: wrist, rx: R * 0.055, ry: R * 0.055, rz: R * 0.055, rings: 8, sectors: 10, slot: 0)
            // Twin pincer jaws
            let jawTop = wrist + SIMD3(-sx * R * 0.05, R * 0.08, R * 0.24)
            let jawBot = wrist + SIMD3(-sx * R * 0.05, -R * 0.08, R * 0.24)
            appendCylinder(p0: wrist, p1: jawTop, r0: R * 0.026, r1: R * 0.012, sides: 8, slot: 0)
            appendCylinder(p0: wrist, p1: jawBot, r0: R * 0.026, r1: R * 0.012, sides: 8, slot: 0)
        }

        // --- Slot 1: Large Forward Hemispherical Acrylic Viewport Dome & Flank Portholes ---
        let domeZ = hullCenterZ + R * 0.66
        // Bolted viewport bezel collar (Slot 0)
        appendCylinder(p0: SIMD3(0, hullCenterY, domeZ - R * 0.10), p1: SIMD3(0, hullCenterY, domeZ + R * 0.08), r0: R * 0.66, r1: R * 0.62, sides: segs, slot: 0)
        // Thick curved crystal-clear acrylic viewport dome (Slot 1)
        appendSphere(center: SIMD3(0, hullCenterY, domeZ), rx: R * 0.56, ry: R * 0.56, rz: R * 0.48, rings: 12, sectors: segs, slot: 1)
        // Warm glowing cabin interior instrument glow behind the acrylic dome (Slot 2)
        appendSphere(center: SIMD3(0, hullCenterY - R * 0.04, domeZ - R * 0.08), rx: R * 0.36, ry: R * 0.32, rz: R * 0.20, rings: 10, sectors: 18, slot: 2)

        // Left & Right Side Observation Portholes
        for sx in [-1.0, 1.0] {
            let px = sx * R * 0.90
            appendCylinder(p0: SIMD3(px - sx * 0.08, hullCenterY + R * 0.08, hullCenterZ + R * 0.14), p1: SIMD3(px + sx * 0.10, hullCenterY + R * 0.08, hullCenterZ + R * 0.14), r0: R * 0.25, r1: R * 0.22, sides: 18, slot: 0)
            appendSphere(center: SIMD3(px + sx * 0.06, hullCenterY + R * 0.08, hullCenterZ + R * 0.14), rx: R * 0.12, ry: R * 0.18, rz: R * 0.18, rings: 8, sectors: 14, slot: 1)
        }

        // --- Slot 2: Twin High-Intensity Bow Halogen Floodlight Pods ---
        for sx in [-1.0, 1.0] {
            let lx = sx * R * 0.58
            let ly = hullCenterY + R * 0.56
            let lz = hullCenterZ + R * 0.72
            // Mounting boom (Slot 0)
            appendCylinder(p0: SIMD3(sx * R * 0.38, hullCenterY + R * 0.68, hullCenterZ + R * 0.42), p1: SIMD3(lx, ly, lz - 0.14), r0: R * 0.04, r1: R * 0.04, sides: 10, slot: 0)
            // Lamp barrel housing (Slot 0)
            appendCylinder(p0: SIMD3(lx, ly, lz - 0.16), p1: SIMD3(lx, ly, lz + 0.08), r0: R * 0.13, r1: R * 0.17, sides: 16, slot: 0)
            // Blazing emissive halogen searchlight lens (Slot 2)
            appendSphere(center: SIMD3(lx, ly, lz + 0.09), rx: R * 0.14, ry: R * 0.14, rz: R * 0.06, rings: 8, sectors: 14, slot: 2)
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

    /// Generates a watertight, manifold 2-slot Sculptural Staghorn Coral Reef & Bioluminescent Anemone Cluster resting on Y = 0.
    /// - Slot 0: Sculpted porous reef rock mound & multi-level organically bifurcating staghorn coral branches.
    /// - Slot 1: Bioluminescent sea-anemone polyps & glowing tube-coral crowns nestled across the reef.
    public static func coralReefCluster(
        radius: Double = 1.6,
        height: Double = 1.8,
        seed: UInt32 = 421
    ) throws -> MeshHandle {
        let R = max(0.5, min(radius, 8.0))
        let H = max(0.5, min(height, 8.0))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        var rng: UInt64 = UInt64(seed) &* 0x9E3779B97F4A7C15 &+ 0xBF58476D1CE4E5B9
        func nextRand() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Double((rng >> 33) & 0xFFFF) / 65535.0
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

        func appendSphere(center: SIMD3<Double>, rx: Double, ry: Double, rz: Double, rings: Int, sectors: Int, slot: UInt32) {
            let topIdx = UInt32(positions.count); positions.append(center + SIMD3(0, ry, 0))
            let botIdx = UInt32(positions.count); positions.append(center + SIMD3(0, -ry, 0))
            var ringStarts: [UInt32] = []
            for r in 1..<rings {
                let phi = (Double(r) / Double(rings)) * .pi
                let sp = sin(phi), cp = cos(phi)
                ringStarts.append(UInt32(positions.count))
                for s in 0..<sectors {
                    let th = (Double(s) / Double(sectors)) * 2.0 * .pi
                    positions.append(center + SIMD3(cos(th) * sp * rx, cp * ry, sin(th) * sp * rz))
                }
            }
            for s in 0..<sectors {
                let sn = (s + 1) % sectors
                faceCounts.append(3); faceIndices.append(contentsOf: [topIdx, ringStarts[0] + UInt32(sn), ringStarts[0] + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,1), SIMD2(1,0.8), SIMD2(0,0.8)])
                faceSlots.append(slot); faceSmooth.append(true)
            }
            for r in 0..<(ringStarts.count - 1) {
                let r0 = ringStarts[r], r1 = ringStarts[r + 1]
                for s in 0..<sectors {
                    let sn = (s + 1) % sectors
                    faceCounts.append(4); faceIndices.append(contentsOf: [r0 + UInt32(s), r0 + UInt32(sn), r1 + UInt32(sn), r1 + UInt32(s)])
                    cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
                    faceSlots.append(slot); faceSmooth.append(true)
                }
            }
            let lastR = ringStarts[ringStarts.count - 1]
            for s in 0..<sectors {
                let sn = (s + 1) % sectors
                faceCounts.append(3); faceIndices.append(contentsOf: [botIdx, lastR + UInt32(s), lastR + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0), SIMD2(0,0.2), SIMD2(1,0.2)])
                faceSlots.append(slot); faceSmooth.append(true)
            }
        }

        // --- Slot 0: Sculpted Porous Calcareous Reef Mound Base ---
        appendSphere(center: SIMD3(0, H * 0.14, 0), rx: R * 0.92, ry: H * 0.22, rz: R * 0.84, rings: 8, sectors: 16, slot: 0)
        for k in 0..<5 {
            let ang = Double(k) * (2.0 * .pi / 5.0) + nextRand() * 0.5
            let dist = R * (0.38 + nextRand() * 0.34)
            let bx = cos(ang) * dist
            let bz = sin(ang) * dist
            appendSphere(center: SIMD3(bx, H * 0.10, bz), rx: R * (0.32 + nextRand() * 0.18), ry: H * (0.14 + nextRand() * 0.10), rz: R * (0.28 + nextRand() * 0.16), rings: 6, sectors: 12, slot: 0)
        }

        // Multi-level organically bifurcating Staghorn Coral branches (Slot 0)
        func growBranch(origin: SIMD3<Double>, dir: SIMD3<Double>, len: Double, rad: Double, depth: Int) {
            let pMid = origin + dir * (len * 0.52) + SIMD3((nextRand() - 0.5) * len * 0.16, len * 0.08, (nextRand() - 0.5) * len * 0.16)
            let pEnd = origin + dir * len
            appendCylinder(p0: origin, p1: pMid, r0: rad, r1: rad * 0.80, sides: 8, slot: 0)
            appendCylinder(p0: pMid, p1: pEnd, r0: rad * 0.80, r1: rad * 0.58, sides: 8, slot: 0)
            appendSphere(center: pEnd, rx: rad * 0.62, ry: rad * 0.62, rz: rad * 0.62, rings: 5, sectors: 8, slot: 0)
            guard depth > 0 else { return }
            let splits = (depth == 2) ? 3 : 2
            for s in 0..<splits {
                let yaw = (Double(s) / Double(splits)) * 2.0 * .pi + nextRand() * 1.1
                let spread = 0.42 + nextRand() * 0.32
                let nextDir = simd_normalize(dir + SIMD3(cos(yaw) * spread, 0.52, sin(yaw) * spread))
                growBranch(origin: pEnd, dir: nextDir, len: len * (0.66 + nextRand() * 0.14), rad: rad * 0.66, depth: depth - 1)
            }
        }

        let mainStems = 6
        for i in 0..<mainStems {
            let a = (Double(i) / Double(mainStems)) * 2.0 * .pi + nextRand() * 0.4
            let d = R * (0.12 + nextRand() * 0.42)
            let base = SIMD3(cos(a) * d, H * 0.18, sin(a) * d)
            let dir = simd_normalize(SIMD3(cos(a) * 0.38, 1.0, sin(a) * 0.38))
            growBranch(origin: base, dir: dir, len: H * (0.36 + nextRand() * 0.16), rad: R * 0.085, depth: 2)
        }

        // --- Slot 1: Glowing Bioluminescent Tube-Coral & Sea-Anemone Polyps ---
        let anemoneClusters = 9
        for c in 0..<anemoneClusters {
            let a = (Double(c) / Double(anemoneClusters)) * 2.0 * .pi + nextRand() * 0.5
            let d = R * (0.18 + nextRand() * 0.58)
            let cx = cos(a) * d
            let cz = sin(a) * d
            let cy = H * (0.16 + (1.0 - d / R) * 0.16)
            // Organ-pipe tube cluster (4..6 glowing flutes per cluster)
            for t in 0..<5 {
                let ta = Double(t) * (2.0 * .pi / 5.0) + nextRand() * 0.4
                let td = R * (0.04 + nextRand() * 0.08)
                let p0 = SIMD3(cx + cos(ta) * td, cy, cz + sin(ta) * td)
                let tubeH = H * (0.14 + nextRand() * 0.24)
                let p1 = p0 + SIMD3(cos(ta) * tubeH * 0.22, tubeH, sin(ta) * tubeH * 0.22)
                let tr = R * (0.032 + nextRand() * 0.022)
                appendCylinder(p0: p0, p1: p1, r0: tr * 0.82, r1: tr * 1.15, sides: 8, slot: 1)
                appendSphere(center: p1, rx: tr * 1.18, ry: tr * 0.72, rz: tr * 1.18, rings: 5, sectors: 8, slot: 1)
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
        let s1IDs = faceIDs.enumerated().compactMap { idx, fid in
            (idx < faceSlots.count && faceSlots[idx] == 1) ? fid : nil
        }
        if !s1IDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: s1IDs, materialSlot: 1).get().mesh
        }
        return mesh
    }
}
