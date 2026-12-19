import Foundation
import simd
import PolyGeometry

// ============================================================================
// V5.4 Orbital Aerospace & Lunar Exploration Generators
// Watertight, manifold Deep-Space Satellite & Apollo/Artemis Lunar Rover
// ============================================================================

public enum OrbitalAerospaceGenerators {

    /// Generates a watertight, manifold 3-slot Deep-Space Telecommunications & Science Satellite with thruster base at Y = 0.
    /// - Slot 0: Octagonal gold-Kapton MLI spacecraft bus, parabolic high-gain dish, tripod feed horn, RCS thrusters & solar array yokes.
    /// - Slot 1: Twin giant articulated multi-panel photovoltaic solar array wings (engineered for V5.4 `circuitTrace`!).
    /// - Slot 2: Optical star-tracker lens, laser-comm transceiver emitter & telemetry status beacon.
    public static func orbitalSatellite(
        wingSpan: Double = 7.4,
        bodyLength: Double = 1.9
    ) throws -> MeshHandle {
        let span = max(2.4, min(wingSpan, 24.0))
        let bodyH = max(0.8, min(bodyLength, 8.0))
        let busR = bodyH * 0.42
        let busCenterY = bodyH * 0.68

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        func appendBox(center: SIMD3<Double>, size: SIMD3<Double>, tiltX: Double = 0.0, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let base = UInt32(positions.count)
            let c = cos(tiltX), s = sin(tiltX)
            let pts: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
            for p in pts {
                positions.append(center + SIMD3(p.x, p.y * c - p.z * s, p.y * s + p.z * c))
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

        // --- Slot 0: Octagonal Gold-Kapton MLI Spacecraft Bus & Apogee Thruster ---
        let busBot = busCenterY - bodyH * 0.44
        let busTop = busCenterY + bodyH * 0.44
        appendCylinder(p0: SIMD3(0, busBot, 0), p1: SIMD3(0, busTop, 0), r0: busR, r1: busR * 0.94, sides: 8, slot: 0, smooth: false)
        // Upper instrument deck collar
        appendCylinder(p0: SIMD3(0, busTop, 0), p1: SIMD3(0, busTop + bodyH * 0.14, 0), r0: busR * 0.80, r1: busR * 0.68, sides: 8, slot: 0, smooth: false)
        // Aft apogee thruster bell resting cleanly at Y = 0
        appendCylinder(p0: SIMD3(0, 0.0, 0), p1: SIMD3(0, busBot, 0), r0: busR * 0.34, r1: busR * 0.18, sides: 18, slot: 0, smooth: true)
        // Subtle glowing ion core at thruster exit (Slot 2)
        appendCylinder(p0: SIMD3(0, 0.015, 0), p1: SIMD3(0, 0.06, 0), r0: busR * 0.24, r1: busR * 0.16, sides: 16, slot: 2, smooth: true)

        // Forward Parabolic High-Gain Communications Dish (+Z face)
        let dishR = busR * 0.98
        let dishZ = busR * 1.15
        let dishY = busCenterY + bodyH * 0.05
        // Dish mounting stalk
        appendCylinder(p0: SIMD3(0, dishY, busR * 0.85), p1: SIMD3(0, dishY, dishZ), r0: busR * 0.10, r1: busR * 0.10, sides: 12, slot: 0)
        // Stepped parabolic dish reflector shell (5 concentric frusta)
        let dishSteps = 5
        for k in 0..<dishSteps {
            let t0 = Double(k) / Double(dishSteps)
            let t1 = Double(k + 1) / Double(dishSteps)
            let r0 = max(0.05, t0 * dishR)
            let r1 = t1 * dishR
            let z0 = dishZ + (t0 * t0) * dishR * 0.34
            let z1 = dishZ + (t1 * t1) * dishR * 0.34
            appendCylinder(p0: SIMD3(0, dishY, z0), p1: SIMD3(0, dishY, z1 + 0.025), r0: r0, r1: r1, sides: 24, slot: 0)
        }
        // Tripod feed-horn struts & glowing RF feed emitter
        let feedPos = SIMD3<Double>(0, dishY, dishZ + dishR * 0.72)
        for s in 0..<3 {
            let a = Double(s) * (2.0 * .pi / 3.0) + (.pi / 6.0)
            let rimPt = SIMD3(cos(a) * dishR * 0.82, dishY + sin(a) * dishR * 0.82, dishZ + dishR * 0.24)
            appendCylinder(p0: rimPt, p1: feedPos, r0: 0.018, r1: 0.014, sides: 8, slot: 0)
        }
        appendCylinder(p0: feedPos - SIMD3(0, 0, 0.05), p1: feedPos + SIMD3(0, 0, 0.07), r0: busR * 0.11, r1: busR * 0.07, sides: 14, slot: 0)
        appendCylinder(p0: feedPos + SIMD3(0, 0, 0.07), p1: feedPos + SIMD3(0, 0, 0.11), r0: busR * 0.06, r1: busR * 0.04, sides: 12, slot: 2)

        // Top Star-Tracker Telescope & Telemetry Mast Beacon (Slot 0 + Slot 2)
        appendCylinder(p0: SIMD3(0, busTop + bodyH * 0.12, 0), p1: SIMD3(0, busTop + bodyH * 0.52, 0), r0: 0.032, r1: 0.022, sides: 12, slot: 0)
        appendCylinder(p0: SIMD3(0, busTop + bodyH * 0.52, 0), p1: SIMD3(0, busTop + bodyH * 0.62, 0), r0: 0.055, r1: 0.042, sides: 12, slot: 2)
        // Side star-tracker optical barrel
        appendCylinder(p0: SIMD3(-busR * 0.36, busTop + bodyH * 0.10, busR * 0.24), p1: SIMD3(-busR * 0.42, busTop + bodyH * 0.28, busR * 0.48), r0: busR * 0.14, r1: busR * 0.18, sides: 14, slot: 0)
        appendCylinder(p0: SIMD3(-busR * 0.42, busTop + bodyH * 0.28, busR * 0.48), p1: SIMD3(-busR * 0.43, busTop + bodyH * 0.30, busR * 0.52), r0: busR * 0.14, r1: busR * 0.14, sides: 14, slot: 2)

        // --- Slot 1: Twin Giant Articulated Photovoltaic Solar Array Wings ---
        let wingPitch = 0.28 // Gently pitched toward the sun for dramatic specular reflections!
        let yokeLen = busR * 0.52
        let panelCount = 3
        let wingStart = busR + yokeLen
        let singleWingLen = max(0.8, span * 0.5 - wingStart)
        let panelLen = singleWingLen / Double(panelCount)
        let panelH = bodyH * 0.72
        let panelThick = 0.042

        for sx in [-1.0, 1.0] {
            // Structural boom yoke (Slot 0)
            appendCylinder(
                p0: SIMD3(sx * busR * 0.92, busCenterY, 0),
                p1: SIMD3(sx * (wingStart + singleWingLen * 0.98), busCenterY, 0),
                r0: 0.040, r1: 0.032, sides: 10, slot: 0
            )
            // 3 Articulated Solar Array Panels per wing (Slot 1 = circuitTrace photovoltaic cells + Slot 0 frame hinges)
            for pIdx in 0..<panelCount {
                let px = sx * (wingStart + (Double(pIdx) + 0.5) * panelLen)
                appendBox(center: SIMD3(px, busCenterY, 0), size: SIMD3(panelLen * 0.94, panelH, panelThick), tiltX: wingPitch, slot: 1)
                // Top & bottom aluminum frame edge rails (Slot 0)
                let frameOffY = cos(wingPitch) * (panelH * 0.5 + 0.022)
                let frameOffZ = sin(wingPitch) * (panelH * 0.5 + 0.022)
                appendBox(center: SIMD3(px, busCenterY + frameOffY,  frameOffZ), size: SIMD3(panelLen * 0.96, 0.042, panelThick * 1.25), tiltX: wingPitch, slot: 0)
                appendBox(center: SIMD3(px, busCenterY - frameOffY, -frameOffZ), size: SIMD3(panelLen * 0.96, 0.042, panelThick * 1.25), tiltX: wingPitch, slot: 0)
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

    /// Generates a watertight, manifold 3-slot Apollo / Artemis Lunar Exploration Rover resting on 4 lunar wheels at Y = 0, facing +Z.
    /// - Slot 0: Tubular titanium chassis, twin crew seats, gold-foil battery/avionics bay, steering console & deployed umbrella high-gain dish.
    /// - Slot 1: 4 wide lunar wire-mesh wheels with hubs, wishbone suspension arms & arched dust fenders.
    /// - Slot 2: Twin forward LED rover floodlights, stereo nav-cam optical lenses & glowing telemetry console display.
    public static func lunarRover(
        length: Double = 3.1,
        width: Double = 2.05
    ) throws -> MeshHandle {
        let L = max(1.6, min(length, 8.0))
        let W = max(1.1, min(width, 5.0))
        let wheelR = min(L * 0.135, 0.44)
        let wheelW = wheelR * 0.56
        let deckY = wheelR * 1.08

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        func appendBox(center: SIMD3<Double>, size: SIMD3<Double>, tiltX: Double = 0.0, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let base = UInt32(positions.count)
            let c = cos(tiltX), s = sin(tiltX)
            let pts: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
            for p in pts {
                positions.append(center + SIMD3(p.x, p.y * c - p.z * s, p.y * s + p.z * c))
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

        // --- Slot 0: Chassis Deck, Gold-Foil Battery Bay, Twin Seats & Deployed High-Gain Dish ---
        let chassisW = W * 0.64
        let chassisL = L * 0.84
        appendBox(center: SIMD3(0, deckY, 0), size: SIMD3(chassisW, 0.14, chassisL), slot: 0)
        // Forward sloped avionics & twin battery radiator compartment
        appendBox(center: SIMD3(0, deckY + 0.24, chassisL * 0.34), size: SIMD3(chassisW * 0.86, 0.38, chassisL * 0.26), slot: 0)
        // Aft geological sample & tool rack pallet
        appendBox(center: SIMD3(0, deckY + 0.26, -chassisL * 0.36), size: SIMD3(chassisW * 0.90, 0.42, chassisL * 0.22), slot: 0)
        // Side safety rails
        for sx in [-1.0, 1.0] {
            let rx = sx * (chassisW * 0.48)
            appendCylinder(p0: SIMD3(rx, deckY + 0.36, -chassisL * 0.44), p1: SIMD3(rx, deckY + 0.36, chassisL * 0.24), r0: 0.022, r1: 0.022, sides: 8, slot: 0)
            appendCylinder(p0: SIMD3(rx, deckY + 0.06,  chassisL * 0.22), p1: SIMD3(rx, deckY + 0.36, chassisL * 0.22), r0: 0.022, r1: 0.022, sides: 8, slot: 0)
            appendCylinder(p0: SIMD3(rx, deckY + 0.06, -chassisL * 0.42), p1: SIMD3(rx, deckY + 0.36, -chassisL * 0.42), r0: 0.022, r1: 0.022, sides: 8, slot: 0)
        }
        // Twin crew seats side-by-side in mid cockpit
        for sx in [-1.0, 1.0] {
            let seatX = sx * chassisW * 0.24
            appendBox(center: SIMD3(seatX, deckY + 0.14, -0.05), size: SIMD3(chassisW * 0.38, 0.08, 0.48), slot: 0)
            appendBox(center: SIMD3(seatX, deckY + 0.46, -0.28), size: SIMD3(chassisW * 0.38, 0.62, 0.08), tiltX: -0.18, slot: 0)
            // Footrest floor bar
            appendBox(center: SIMD3(seatX, deckY + 0.10, 0.38), size: SIMD3(chassisW * 0.34, 0.04, 0.14), tiltX: 0.35, slot: 0)
        }
        // Center control console pedestal + glowing telemetry display (Slot 2)
        appendBox(center: SIMD3(0, deckY + 0.36, 0.24), size: SIMD3(0.22, 0.42, 0.22), tiltX: -0.22, slot: 0)
        appendBox(center: SIMD3(0, deckY + 0.56, 0.20), size: SIMD3(0.18, 0.12, 0.04), tiltX: -0.55, slot: 2)
        // T-handle lunar drive stick
        appendCylinder(p0: SIMD3(0, deckY + 0.42, 0.12), p1: SIMD3(0, deckY + 0.66, 0.06), r0: 0.016, r1: 0.016, sides: 8, slot: 0)
        appendCylinder(p0: SIMD3(-0.08, deckY + 0.66, 0.06), p1: SIMD3(0.08, deckY + 0.66, 0.06), r0: 0.018, r1: 0.018, sides: 8, slot: 0)

        // Deployed Apollo Umbrella High-Gain Communications Dish (front-right mast!)
        let dishMastBase = SIMD3<Double>(chassisW * 0.34, deckY + 0.42, chassisL * 0.32)
        let dishCenter = dishMastBase + SIMD3(0.06, 0.88, 0.08)
        appendCylinder(p0: dishMastBase, p1: dishCenter, r0: 0.028, r1: 0.022, sides: 10, slot: 0)
        let dishR = W * 0.26
        for k in 0..<4 {
            let t0 = Double(k) / 4.0, t1 = Double(k + 1) / 4.0
            let r0 = max(0.03, t0 * dishR), r1 = t1 * dishR
            let y0 = dishCenter.y + (t0 * t0) * dishR * 0.32
            let y1 = dishCenter.y + (t1 * t1) * dishR * 0.32
            appendCylinder(p0: SIMD3(dishCenter.x, y0, dishCenter.z), p1: SIMD3(dishCenter.x, y1 + 0.02, dishCenter.z), r0: r0, r1: r1, sides: 20, slot: 0)
        }
        appendCylinder(p0: dishCenter, p1: dishCenter + SIMD3(0, dishR * 0.62, 0), r0: 0.022, r1: 0.014, sides: 10, slot: 0)
        appendCylinder(p0: dishCenter + SIMD3(0, dishR * 0.62, 0), p1: dishCenter + SIMD3(0, dishR * 0.72, 0), r0: 0.032, r1: 0.024, sides: 10, slot: 2)

        // Forward Stereo Science Camera Mast (front-left) + Glowing Optical Lenses (Slot 2)
        let camMastBase = SIMD3<Double>(-chassisW * 0.34, deckY + 0.42, chassisL * 0.36)
        let camHead = camMastBase + SIMD3(0, 0.76, 0.04)
        appendCylinder(p0: camMastBase, p1: camHead, r0: 0.026, r1: 0.022, sides: 10, slot: 0)
        appendBox(center: camHead, size: SIMD3(0.28, 0.14, 0.16), slot: 0)
        for ex in [-0.07, 0.07] {
            appendCylinder(p0: camHead + SIMD3(ex, 0, 0.07), p1: camHead + SIMD3(ex, 0, 0.12), r0: 0.040, r1: 0.036, sides: 12, slot: 2)
        }

        // Twin Forward LED Rover Floodlights (Slot 0 housing + Slot 2 blazing emitter)
        for sx in [-1.0, 1.0] {
            let lx = sx * chassisW * 0.32
            let ly = deckY + 0.30
            let lz = chassisL * 0.47
            appendCylinder(p0: SIMD3(lx, ly, lz - 0.05), p1: SIMD3(lx, ly, lz + 0.06), r0: 0.075, r1: 0.088, sides: 14, slot: 0)
            appendCylinder(p0: SIMD3(lx, ly, lz + 0.06), p1: SIMD3(lx, ly, lz + 0.09), r0: 0.072, r1: 0.068, sides: 14, slot: 2)
        }

        // --- Slot 1: 4 Wide Lunar Mesh Wheels resting cleanly on Y = 0, Suspension Wishbones & Arched Fenders ---
        let trackHalfX = W * 0.5 - wheelW * 0.5
        let axleZ = L * 0.36
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                let wx = sx * trackHalfX
                let wz = sz * axleZ
                // Suspension upper & lower wishbone struts (Slot 0)
                appendCylinder(p0: SIMD3(sx * chassisW * 0.45, deckY, wz), p1: SIMD3(wx - sx * wheelW * 0.45, wheelR, wz), r0: 0.034, r1: 0.030, sides: 10, slot: 0)
                appendCylinder(p0: SIMD3(sx * chassisW * 0.42, deckY + 0.14, wz - sz * 0.12), p1: SIMD3(wx - sx * wheelW * 0.45, wheelR + 0.04, wz), r0: 0.024, r1: 0.024, sides: 8, slot: 0)
                // Wide Lunar Mesh Tire Cylinder (Slot 1) resting strictly on Y = 0
                appendCylinder(
                    p0: SIMD3(wx - wheelW * 0.5, wheelR, wz),
                    p1: SIMD3(wx + wheelW * 0.5, wheelR, wz),
                    r0: wheelR, r1: wheelR, sides: 24, slot: 1
                )
                // Inner hub cap ring (Slot 0)
                appendCylinder(
                    p0: SIMD3(wx - wheelW * 0.54, wheelR, wz),
                    p1: SIMD3(wx + wheelW * 0.54, wheelR, wz),
                    r0: wheelR * 0.46, r1: wheelR * 0.46, sides: 16, slot: 0
                )
                // Arched dust fender canopy over each wheel (Slot 0)
                appendBox(center: SIMD3(wx, wheelR * 2.08, wz), size: SIMD3(wheelW * 1.12, 0.036, wheelR * 1.55), slot: 0)
                appendBox(center: SIMD3(wx, wheelR * 1.94, wz + sz * wheelR * 0.78), size: SIMD3(wheelW * 1.12, 0.036, wheelR * 0.56), tiltX: sz * 0.55, slot: 0)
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
}
