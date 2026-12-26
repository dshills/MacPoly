import Foundation
import simd

/// V7.1 Monumental Engineering & Hydraulic Architecture Generators
/// - `dutchWindmill`: Tapered octagonal Dutch smock windmill, timber gallery stage, thatched cap & 4 lattice sails.
/// - `crystalFountain`: Tiered Art-Deco/fantasy illuminated cascading fountain with octagonal basin, fluted bowls & water arcs.
public enum MonumentalEngineeringGenerators {

    private struct Builder {
        var positions: [SIMD3<Float>] = []
        var faceCornerCounts: [UInt32] = []
        var faceVertexIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var materialSlots: [UInt16] = []

        mutating func addQuad(
            _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>,
            slot: UInt16,
            uvA: SIMD2<Float> = SIMD2(0, 0),
            uvB: SIMD2<Float> = SIMD2(1, 0),
            uvC: SIMD2<Float> = SIMD2(1, 1),
            uvD: SIMD2<Float> = SIMD2(0, 1)
        ) {
            let base = UInt32(positions.count)
            positions.append(contentsOf: [a, b, c, d])
            faceCornerCounts.append(4)
            faceVertexIndices.append(contentsOf: [base, base + 1, base + 2, base + 3])
            cornerUVs.append(contentsOf: [uvA, uvB, uvC, uvD])
            materialSlots.append(slot)
        }

        mutating func addTri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, slot: UInt16) {
            let base = UInt32(positions.count)
            positions.append(contentsOf: [a, b, c])
            faceCornerCounts.append(3)
            faceVertexIndices.append(contentsOf: [base, base + 1, base + 2])
            cornerUVs.append(contentsOf: [SIMD2(0, 0), SIMD2(1, 0), SIMD2(0.5, 1)])
            materialSlots.append(slot)
        }

        mutating func addBox(center: SIMD3<Float>, size: SIMD3<Float>, slot: UInt16) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let p000 = center + SIMD3(-hx, -hy, -hz)
            let p100 = center + SIMD3( hx, -hy, -hz)
            let p110 = center + SIMD3( hx,  hy, -hz)
            let p010 = center + SIMD3(-hx,  hy, -hz)
            let p001 = center + SIMD3(-hx, -hy,  hz)
            let p101 = center + SIMD3( hx, -hy,  hz)
            let p111 = center + SIMD3( hx,  hy,  hz)
            let p011 = center + SIMD3(-hx,  hy,  hz)
            addQuad(p001, p101, p111, p011, slot: slot)
            addQuad(p100, p000, p010, p110, slot: slot)
            addQuad(p101, p100, p110, p111, slot: slot)
            addQuad(p000, p001, p011, p010, slot: slot)
            addQuad(p011, p111, p110, p010, slot: slot)
            addQuad(p000, p100, p101, p001, slot: slot)
        }

        mutating func addOrientedBox(
            center: SIMD3<Float>,
            axisX: SIMD3<Float>,
            axisY: SIMD3<Float>,
            axisZ: SIMD3<Float>,
            size: SIMD3<Float>,
            slot: UInt16
        ) {
            let hx = axisX * (size.x * 0.5)
            let hy = axisY * (size.y * 0.5)
            let hz = axisZ * (size.z * 0.5)
            let p000 = center - hx - hy - hz
            let p100 = center + hx - hy - hz
            let p110 = center + hx + hy - hz
            let p010 = center - hx + hy - hz
            let p001 = center - hx - hy + hz
            let p101 = center + hx - hy + hz
            let p111 = center + hx + hy + hz
            let p011 = center - hx + hy + hz
            addQuad(p001, p101, p111, p011, slot: slot)
            addQuad(p100, p000, p010, p110, slot: slot)
            addQuad(p101, p100, p110, p111, slot: slot)
            addQuad(p000, p001, p011, p010, slot: slot)
            addQuad(p011, p111, p110, p010, slot: slot)
            addQuad(p000, p100, p101, p001, slot: slot)
        }

        mutating func addFrustum(
            center: SIMD3<Float>,
            rBottom: Float,
            rTop: Float,
            height: Float,
            segments: Int,
            slot: UInt16,
            capBottom: Bool = true,
            capTop: Bool = true
        ) {
            let y0 = center.y - height * 0.5
            let y1 = center.y + height * 0.5
            var bot: [SIMD3<Float>] = []
            var top: [SIMD3<Float>] = []
            for i in 0..<segments {
                let a = Float(i) / Float(segments) * 2.0 * .pi
                let ca = cos(a), sa = sin(a)
                bot.append(SIMD3(center.x + ca * rBottom, y0, center.z + sa * rBottom))
                top.append(SIMD3(center.x + ca * rTop, y1, center.z + sa * rTop))
            }
            for i in 0..<segments {
                let j = (i + 1) % segments
                let u0 = Float(i) / Float(segments)
                let u1 = Float(i + 1) / Float(segments)
                addQuad(bot[i], bot[j], top[j], top[i], slot: slot, uvA: SIMD2(u0, 0), uvB: SIMD2(u1, 0), uvC: SIMD2(u1, 1), uvD: SIMD2(u0, 1))
                if capTop && rTop > 1e-4 {
                    addTri(SIMD3(center.x, y1, center.z), top[i], top[j], slot: slot)
                }
                if capBottom && rBottom > 1e-4 {
                    addTri(SIMD3(center.x, y0, center.z), bot[j], bot[i], slot: slot)
                }
            }
        }

        mutating func addTube(
            from p0: SIMD3<Float>,
            to p1: SIMD3<Float>,
            r0: Float,
            r1: Float,
            segments: Int,
            slot: UInt16
        ) {
            let dir = p1 - p0
            let len = simd_length(dir)
            guard len > 1e-5 else { return }
            let axis = dir / len
            let upRef: SIMD3<Float> = abs(axis.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
            let right = simd_normalize(simd_cross(upRef, axis))
            let fwd = simd_cross(axis, right)
            var ring0: [SIMD3<Float>] = []
            var ring1: [SIMD3<Float>] = []
            for i in 0..<segments {
                let a = Float(i) / Float(segments) * 2.0 * .pi
                let offset = right * cos(a) + fwd * sin(a)
                ring0.append(p0 + offset * r0)
                ring1.append(p1 + offset * r1)
            }
            for i in 0..<segments {
                let j = (i + 1) % segments
                addQuad(ring0[i], ring0[j], ring1[j], ring1[i], slot: slot)
            }
        }

        func build() throws -> MeshHandle {
            let doublePositions = positions.map { SIMD3<Double>(Double($0.x), Double($0.y), Double($0.z)) }
            var mesh = try MeshHandle.buildFromRaw(
                id: MeshID(),
                positions: doublePositions,
                faceCornerCounts: faceCornerCounts,
                faceVertexIndices: faceVertexIndices,
                cornerUVs: cornerUVs,
                allowReadOnlyFallback: false
            ).get().mesh
            mesh = try mesh.recalculateNormals(outward: true).get().mesh
            let faceIDs = mesh.faces.map(\.id)
            if faceIDs.count == materialSlots.count {
                for slotIdx in UInt32(0)...UInt32(2) {
                    let matching = zip(faceIDs, materialSlots).compactMap { UInt32($0.1) == slotIdx ? $0.0 : nil }
                    if !matching.isEmpty {
                        mesh = try mesh.setFaceAttributes(faceIDs: matching, materialSlot: slotIdx).get().mesh
                    }
                }
            }
            return try mesh.withPartsRightSideOut()
        }
    }

    // MARK: - 1. Dutch Smock Windmill (3 material slots: 0=tower/thatch, 1=timber/sails, 2=canvas/stone trim)

    public static func dutchWindmill(height: Double = 6.4, sailSpan: Double = 4.6) throws -> MeshHandle {
        let H = Float(max(2.5, min(20.0, height)))
        let span = Float(max(2.0, min(14.0, sailSpan)))
        let rBase = H * 0.27
        let rMid = H * 0.21
        let rNeck = H * 0.145
        var b = Builder()

        // Stone octagonal plinth (slot 2)
        let plinthH = H * 0.14
        b.addFrustum(center: SIMD3(0, plinthH * 0.5, 0), rBottom: rBase * 1.12, rTop: rBase * 1.04, height: plinthH, segments: 8, slot: 2)

        // Lower smock tower (slot 0)
        let lowerH = H * 0.26
        let galleryY = plinthH + lowerH
        b.addFrustum(center: SIMD3(0, plinthH + lowerH * 0.5, 0), rBottom: rBase, rTop: rMid, height: lowerH, segments: 8, slot: 0)

        // Timber gallery stage platform + radial support struts + balustrade (slot 1)
        let galleryR = rMid * 1.52
        b.addFrustum(center: SIMD3(0, galleryY, 0), rBottom: galleryR, rTop: galleryR, height: H * 0.025, segments: 16, slot: 1)
        let railY = galleryY + H * 0.085
        for i in 0..<16 {
            let a0 = Float(i) / 16.0 * 2.0 * .pi
            let a1 = Float(i + 1) / 16.0 * 2.0 * .pi
            let p0 = SIMD3<Float>(cos(a0) * galleryR * 0.96, galleryY, sin(a0) * galleryR * 0.96)
            let p1 = SIMD3<Float>(cos(a1) * galleryR * 0.96, galleryY, sin(a1) * galleryR * 0.96)
            b.addTube(from: p0, to: p0 + SIMD3(0, H * 0.085, 0), r0: H * 0.008, r1: H * 0.008, segments: 6, slot: 1)
            b.addTube(from: SIMD3(p0.x, railY, p0.z), to: SIMD3(p1.x, railY, p1.z), r0: H * 0.009, r1: H * 0.009, segments: 6, slot: 1)
            if i % 2 == 0 {
                let inner = SIMD3<Float>(cos(a0) * rMid * 0.92, galleryY - H * 0.13, sin(a0) * rMid * 0.92)
                b.addTube(from: inner, to: p0, r0: H * 0.012, r1: H * 0.010, segments: 6, slot: 1)
            }
        }

        // Upper tapered thatched octagonal body (slot 0)
        let upperH = H * 0.42
        let capBaseY = galleryY + upperH
        b.addFrustum(center: SIMD3(0, galleryY + upperH * 0.5, 0), rBottom: rMid * 0.96, rTop: rNeck, height: upperH, segments: 8, slot: 0)

        // Domed boat-shaped thatched cap (slot 0 + timber ridge slot 1)
        let capH = H * 0.18
        let capTiers = 4
        for t in 0..<capTiers {
            let f0 = Float(t) / Float(capTiers)
            let f1 = Float(t + 1) / Float(capTiers)
            let r0 = rNeck * (1.14 - 0.85 * f0 * f0)
            let r1 = rNeck * max(0.06, 1.14 - 0.85 * f1 * f1)
            let y0 = capBaseY + f0 * capH
            let y1 = capBaseY + f1 * capH
            b.addFrustum(center: SIMD3(0, (y0 + y1) * 0.5, 0), rBottom: r0, rTop: r1, height: y1 - y0, segments: 12, slot: 0, capBottom: t == 0, capTop: t == capTiers - 1)
        }

        // Arched entrance door + 2 upper windows with timber frames (slot 1 & slot 2)
        b.addBox(center: SIMD3(0, plinthH * 0.55, rBase * 1.07), size: SIMD3(rBase * 0.42, plinthH * 0.85, H * 0.04), slot: 1)
        b.addBox(center: SIMD3(0, galleryY + upperH * 0.42, rMid * 0.88), size: SIMD3(H * 0.075, H * 0.11, H * 0.03), slot: 2)
        b.addBox(center: SIMD3(0, galleryY + upperH * 0.42, -rMid * 0.88), size: SIMD3(H * 0.075, H * 0.11, H * 0.03), slot: 2)

        // Rear tailpole bracing assembly (slot 1)
        let tailTop = SIMD3<Float>(0, capBaseY + capH * 0.35, -rNeck * 1.1)
        let tailBot = SIMD3<Float>(0, galleryY + H * 0.03, -galleryR * 1.05)
        b.addTube(from: tailTop, to: tailBot, r0: H * 0.018, r1: H * 0.022, segments: 8, slot: 1)
        b.addTube(from: SIMD3(-rNeck * 0.7, capBaseY + capH * 0.25, -rNeck * 0.8), to: tailBot, r0: H * 0.011, r1: H * 0.011, segments: 6, slot: 1)
        b.addTube(from: SIMD3( rNeck * 0.7, capBaseY + capH * 0.25, -rNeck * 0.8), to: tailBot, r0: H * 0.011, r1: H * 0.011, segments: 6, slot: 1)

        // Windshaft hub + 4 sweeping Dutch lattice sails (tilted 8 deg upward for realism!)
        let hubCenter = SIMD3<Float>(0, capBaseY + capH * 0.48, rNeck * 1.25)
        b.addTube(from: SIMD3(0, capBaseY + capH * 0.44, rNeck * 0.35), to: hubCenter + SIMD3(0, 0.03, H * 0.04), r0: H * 0.035, r1: H * 0.032, segments: 10, slot: 1)

        let armLen = span * 0.5
        let sailW = armLen * 0.24
        for s in 0..<4 {
            let angle = Float(s) * (.pi * 0.5) + 0.42 // dramatic X-pose
            let radial = SIMD3<Float>(cos(angle), sin(angle), 0)
            let tang = SIMD3<Float>(-sin(angle), cos(angle), 0)
            let fwd = SIMD3<Float>(0, 0, 1)

            // Main timber stock spar (slot 1)
            let sparStart = hubCenter + radial * (H * 0.02)
            let sparEnd = hubCenter + radial * armLen
            b.addTube(from: sparStart, to: sparEnd, r0: H * 0.019, r1: H * 0.010, segments: 6, slot: 1)

            // Trailing lattice edge bar (slot 1)
            let trailStart = hubCenter + radial * (armLen * 0.22) + tang * sailW + fwd * (H * 0.014)
            let trailEnd = hubCenter + radial * (armLen * 0.98) + tang * (sailW * 0.88) + fwd * (H * 0.014)
            b.addTube(from: trailStart, to: trailEnd, r0: H * 0.008, r1: H * 0.007, segments: 6, slot: 1)

            // 9 lattice cross-bars (slot 1)
            for k in 0...8 {
                let t = 0.22 + Float(k) / 8.0 * 0.76
                let a = hubCenter + radial * (armLen * t)
                let c = a + tang * (sailW * (1.0 - 0.12 * Float(k) / 8.0)) + fwd * (H * 0.014)
                b.addTube(from: a, to: c, r0: H * 0.006, r1: H * 0.006, segments: 5, slot: 1)
            }

            // Stretched sail cloth panel (slot 2) — double-sided thin oriented box
            let sailCenter = hubCenter + radial * (armLen * 0.60) + tang * (sailW * 0.47) + fwd * (H * 0.018)
            b.addOrientedBox(
                center: sailCenter,
                axisX: radial,
                axisY: tang,
                axisZ: fwd,
                size: SIMD3(armLen * 0.74, sailW * 0.88, H * 0.006),
                slot: 2
            )
        }

        return try b.build()
    }

    // MARK: - 2. Tiered Crystal Fountain (3 material slots: 0=stone basin, 1=brass trim, 2=crystal water/glow)

    public static func crystalFountain(radius: Double = 2.6, height: Double = 3.6) throws -> MeshHandle {
        let R = Float(max(1.0, min(10.0, radius)))
        let H = Float(max(1.4, min(12.0, height)))
        var b = Builder()

        // Octagonal stepped outer curb & basin wall (slot 0)
        let curbH = H * 0.15
        b.addFrustum(center: SIMD3(0, curbH * 0.25, 0), rBottom: R * 1.08, rTop: R * 1.05, height: curbH * 0.5, segments: 8, slot: 0)
        // Outer basin ring segments so water sits inside cleanly
        let wallSegs = 8
        let wallThick = R * 0.11
        for i in 0..<wallSegs {
            let a0 = Float(i) / Float(wallSegs) * 2.0 * .pi
            let a1 = Float(i + 1) / Float(wallSegs) * 2.0 * .pi
            let rOut = R
            let rIn = R - wallThick
            let pO0 = SIMD3<Float>(cos(a0) * rOut, curbH * 0.5, sin(a0) * rOut)
            let pO1 = SIMD3<Float>(cos(a1) * rOut, curbH * 0.5, sin(a1) * rOut)
            let pI0 = SIMD3<Float>(cos(a0) * rIn,  curbH * 0.5, sin(a0) * rIn)
            let pI1 = SIMD3<Float>(cos(a1) * rIn,  curbH * 0.5, sin(a1) * rIn)
            let dy = SIMD3<Float>(0, curbH * 0.85, 0)
            b.addQuad(pO0, pO1, pO1 + dy, pO0 + dy, slot: 0)
            b.addQuad(pI1, pI0, pI0 + dy, pI1 + dy, slot: 0)
            b.addQuad(pI0 + dy, pI1 + dy, pO1 + dy, pO0 + dy, slot: 1) // brass rim coping
        }

        // Shimmering basin water mirror disc (slot 2)
        b.addFrustum(center: SIMD3(0, curbH * 1.05, 0), rBottom: R - wallThick * 0.85, rTop: R - wallThick * 0.85, height: H * 0.03, segments: 16, slot: 2)

        // Central fluted pedestal & spire column (slot 0 + brass rings slot 1)
        let pedH = H * 0.34
        b.addFrustum(center: SIMD3(0, curbH + pedH * 0.5, 0), rBottom: R * 0.24, rTop: R * 0.16, height: pedH, segments: 12, slot: 0)
        b.addFrustum(center: SIMD3(0, curbH + pedH, 0), rBottom: R * 0.22, rTop: R * 0.22, height: H * 0.035, segments: 16, slot: 1)

        // Lower wide fluted crystal bowl (slot 0 under-shell + slot 2 glowing crystal rim/water)
        let bowl1Y = curbH + pedH + H * 0.04
        b.addFrustum(center: SIMD3(0, bowl1Y, 0), rBottom: R * 0.20, rTop: R * 0.58, height: H * 0.12, segments: 16, slot: 0)
        b.addFrustum(center: SIMD3(0, bowl1Y + H * 0.065, 0), rBottom: R * 0.59, rTop: R * 0.59, height: H * 0.025, segments: 16, slot: 1)
        b.addFrustum(center: SIMD3(0, bowl1Y + H * 0.055, 0), rBottom: R * 0.55, rTop: R * 0.55, height: H * 0.02, segments: 16, slot: 2)

        // Upper stem + upper crystal bowl (slot 0 + slot 1 + slot 2)
        let stem2H = H * 0.24
        b.addFrustum(center: SIMD3(0, bowl1Y + H * 0.06 + stem2H * 0.5, 0), rBottom: R * 0.15, rTop: R * 0.10, height: stem2H, segments: 12, slot: 0)
        let bowl2Y = bowl1Y + H * 0.06 + stem2H
        b.addFrustum(center: SIMD3(0, bowl2Y, 0), rBottom: R * 0.11, rTop: R * 0.34, height: H * 0.09, segments: 16, slot: 0)
        b.addFrustum(center: SIMD3(0, bowl2Y + H * 0.05, 0), rBottom: R * 0.35, rTop: R * 0.35, height: H * 0.022, segments: 16, slot: 1)
        b.addFrustum(center: SIMD3(0, bowl2Y + H * 0.042, 0), rBottom: R * 0.32, rTop: R * 0.32, height: H * 0.018, segments: 16, slot: 2)

        // Finial nozzle spire + vertical water plume (slot 1 + slot 2)
        let finY = bowl2Y + H * 0.05
        b.addFrustum(center: SIMD3(0, finY + H * 0.08, 0), rBottom: R * 0.08, rTop: R * 0.025, height: H * 0.16, segments: 10, slot: 1)
        b.addFrustum(center: SIMD3(0, finY + H * 0.22, 0), rBottom: R * 0.022, rTop: R * 0.065, height: H * 0.16, segments: 10, slot: 2)

        // 8 graceful parabolic crystal water arcs cascading from upper bowl -> lower bowl -> main basin (slot 2)
        for i in 0..<8 {
            let a = Float(i) / 8.0 * 2.0 * .pi
            let ca = cos(a), sa = sin(a)
            // Upper-to-lower arc
            var prev = SIMD3<Float>(ca * R * 0.33, bowl2Y + H * 0.045, sa * R * 0.33)
            for s in 1...5 {
                let t = Float(s) / 5.0
                let rr = R * (0.33 + 0.18 * t)
                let yy = (bowl2Y + H * 0.045) * (1.0 - t * t) + (bowl1Y + H * 0.06) * (t * t) + sin(t * .pi) * H * 0.05
                let cur = SIMD3<Float>(ca * rr, yy, sa * rr)
                b.addTube(from: prev, to: cur, r0: R * 0.014, r1: R * 0.012, segments: 6, slot: 2)
                prev = cur
            }
            // Lower-to-basin arc
            let a2 = a + .pi / 8.0
            let ca2 = cos(a2), sa2 = sin(a2)
            var prev2 = SIMD3<Float>(ca2 * R * 0.57, bowl1Y + H * 0.06, sa2 * R * 0.57)
            for s in 1...5 {
                let t = Float(s) / 5.0
                let rr = R * (0.57 + 0.23 * t)
                let yy = (bowl1Y + H * 0.06) * (1.0 - t * t) + (curbH * 1.06) * (t * t) + sin(t * .pi) * H * 0.06
                let cur = SIMD3<Float>(ca2 * rr, yy, sa2 * rr)
                b.addTube(from: prev2, to: cur, r0: R * 0.016, r1: R * 0.013, segments: 6, slot: 2)
                prev2 = cur
            }
            // Brass perimeter nozzle jet shooting inward from basin rim
            let rimPt = SIMD3<Float>(ca * R * 0.88, curbH * 1.32, sa * R * 0.88)
            var prev3 = rimPt
            for s in 1...5 {
                let t = Float(s) / 5.0
                let rr = R * (0.88 - 0.36 * t)
                let yy = curbH * 1.32 + sin(t * .pi) * H * 0.24 - t * H * 0.04
                let cur = SIMD3<Float>(ca * rr, yy, sa * rr)
                b.addTube(from: prev3, to: cur, r0: R * 0.012, r1: R * 0.010, segments: 6, slot: 2)
                prev3 = cur
            }
        }

        return try b.build()
    }
}
