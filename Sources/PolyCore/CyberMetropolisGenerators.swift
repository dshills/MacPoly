import Foundation
import simd

/// V7.3 Cyber Metropolis Transit & Holographic Megastructure Generators
/// - `cyberMonorailTrain`: Sleek aerodynamic maglev monorail train & elevated guideway beam with glowing neon propulsion strips & panoramic cabin windows.
/// - `holoBillboardTower`: Towering cyberpunk steel-truss communications pylon with cantilevered holographic neon billboards, radar dishes & warning beacon.
public enum CyberMetropolisGenerators {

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
            let n = max(6, sides)
            let base = positions.count
            for i in 0..<n {
                let a = Double(i) / Double(n) * 2.0 * .pi
                positions.append(centerBottom + SIMD3(cos(a) * rBottom, 0, sin(a) * rBottom))
            }
            for i in 0..<n {
                let a = Double(i) / Double(n) * 2.0 * .pi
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

        mutating func addTube(from a: SIMD3<Double>, to b: SIMD3<Double>, rA: Double, rB: Double, sides: Int, slot: UInt32) {
            let dir = b - a
            let len = simd_length(dir)
            guard len > 1e-5 else { return }
            let axis = dir / len
            let upRef: SIMD3<Double> = abs(axis.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
            let u = simd_normalize(simd_cross(upRef, axis))
            let v = simd_cross(axis, u)
            let n = max(5, sides)
            let base = positions.count
            for i in 0..<n {
                let ang = Double(i) / Double(n) * 2.0 * .pi
                positions.append(a + (u * cos(ang) + v * sin(ang)) * rA)
            }
            for i in 0..<n {
                let ang = Double(i) / Double(n) * 2.0 * .pi
                positions.append(b + (u * cos(ang) + v * sin(ang)) * rB)
            }
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([base + i, base + next, base + n + next, base + n + i])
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

    // MARK: - 1. Cyber Maglev Monorail Train & Guideway (3 material slots: 0=aerospace hull/track, 1=panoramic glass, 2=neon maglev strips)

    public static func cyberMonorailTrain(length: Double = 16.0) throws -> MeshHandle {
        let L = max(8.0, min(40.0, length))
        let bodyW = 2.05
        let bodyH = 2.15
        let railY = 3.2
        var b = Builder()

        // Elevated concrete-steel maglev guideway girder + 3 Y-shaped support pylons (slot 0)
        let trackL = L * 1.85
        b.addBox(center: SIMD3(0, railY - 0.55, 0), size: SIMD3(trackL, 0.72, 1.12), slot: 0)
        // Twin glowing neon guideway induction rails along both flanks (slot 2)
        b.addBox(center: SIMD3(0, railY - 0.38,  0.58), size: SIMD3(trackL, 0.08, 0.06), slot: 2)
        b.addBox(center: SIMD3(0, railY - 0.38, -0.58), size: SIMD3(trackL, 0.08, 0.06), slot: 2)

        for pIdx in -1...1 {
            let px = Double(pIdx) * (trackL * 0.36)
            b.addBox(center: SIMD3(px, (railY - 0.85) * 0.5, 0), size: SIMD3(0.95, railY - 0.85, 0.95), slot: 0)
            b.addBox(center: SIMD3(px, 0.14, 0), size: SIMD3(1.45, 0.28, 1.45), slot: 0)
            // Illuminated vertical pylon strip (slot 2)
            b.addBox(center: SIMD3(px, (railY - 0.9) * 0.5, 0.49), size: SIMD3(0.10, railY - 1.3, 0.05), slot: 2)
        }

        // Main aerodynamic fuselage cars (3 articulated cars along X axis, hovering 0.14m above track!)
        let carY = railY + 0.05 + bodyH * 0.5
        let coreLen = L * 0.74
        b.addBox(center: SIMD3(0, carY, 0), size: SIMD3(coreLen, bodyH, bodyW), slot: 0)
        // Sloped aerodynamic upper crown along train roof (slot 0)
        b.addBox(center: SIMD3(0, carY + bodyH * 0.52, 0), size: SIMD3(coreLen * 0.96, 0.28, bodyW * 0.72), slot: 0)
        // Lower maglev skirt wrapping the guideway (slot 0)
        b.addBox(center: SIMD3(0, railY - 0.05,  bodyW * 0.44), size: SIMD3(coreLen * 1.04, 0.55, 0.24), slot: 0)
        b.addBox(center: SIMD3(0, railY - 0.05, -bodyW * 0.44), size: SIMD3(coreLen * 1.04, 0.55, 0.24), slot: 0)

        // Tapered bullet-train nose & tail cones (+X and -X)
        let noseLen = L * 0.15
        for dir in [-1.0, 1.0] {
            for s in 0..<4 {
                let t = (Double(s) + 0.5) / 4.0
                let nx = dir * (coreLen * 0.5 + noseLen * t)
                let scaleH = 1.0 - 0.62 * t * t
                let scaleW = 1.0 - 0.42 * t
                let ny = carY - (bodyH * (1.0 - scaleH) * 0.45)
                b.addBox(center: SIMD3(nx, ny, 0), size: SIMD3(noseLen / 4.0 * 1.08, bodyH * scaleH, bodyW * scaleW), slot: s >= 1 ? 1 : 0)
            }
            // Blazing V-shaped LED headlight bar at nose & tail (slot 2)
            let tipX = dir * (coreLen * 0.5 + noseLen * 0.96)
            b.addBox(center: SIMD3(tipX, carY - 0.48, 0), size: SIMD3(0.14, 0.16, bodyW * 0.58), slot: 2)
        }

        // Continuous panoramic tinted window ribbon + vertical mullion pillars + glowing lower neon accent stripe
        let nBays = 6
        let bayW = coreLen / Double(nBays)
        for i in 0..<nBays {
            let bx = -coreLen * 0.5 + (Double(i) + 0.5) * bayW
            b.addBox(center: SIMD3(bx, carY + 0.20,  bodyW * 0.505), size: SIMD3(bayW * 0.80, bodyH * 0.42, 0.05), slot: 1)
            b.addBox(center: SIMD3(bx, carY + 0.20, -bodyW * 0.505), size: SIMD3(bayW * 0.80, bodyH * 0.42, 0.05), slot: 1)
        }
        // Full-length blazing neon stripe along both train flanks (slot 2)
        b.addBox(center: SIMD3(0, carY - 0.46,  bodyW * 0.515), size: SIMD3(coreLen * 1.06, 0.12, 0.05), slot: 2)
        b.addBox(center: SIMD3(0, carY - 0.46, -bodyW * 0.515), size: SIMD3(coreLen * 1.06, 0.12, 0.05), slot: 2)
        // Roofline plasma trim bar (slot 2)
        b.addBox(center: SIMD3(0, carY + bodyH * 0.66, 0), size: SIMD3(coreLen * 0.88, 0.06, 0.16), slot: 2)

        return try b.build()
    }

    // MARK: - 2. Holographic Billboard & Comms Megatower (3 material slots: 0=dark truss steel, 1=holographic neon display, 2=accent emissive beacon)

    public static func holoBillboardTower(height: Double = 12.0) throws -> MeshHandle {
        let H = max(5.0, min(32.0, height))
        let baseW = H * 0.20
        var b = Builder()

        // Armored concrete-steel foundation pedestal (slot 0)
        b.addBox(center: SIMD3(0, H * 0.05, 0), size: SIMD3(baseW * 1.35, H * 0.10, baseW * 1.35), slot: 0)

        // 4 tapered steel corner truss legs rising to 78% height + horizontal bracing collars (slot 0)
        let topW = baseW * 0.42
        let trussH = H * 0.78
        let corners: [(Double, Double)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        for (sx, sz) in corners {
            let bot = SIMD3<Double>(sx * baseW * 0.5, H * 0.10, sz * baseW * 0.5)
            let top = SIMD3<Double>(sx * topW * 0.5, trussH, sz * topW * 0.5)
            b.addTube(from: bot, to: top, rA: H * 0.018, rB: H * 0.011, sides: 6, slot: 0)
        }

        let tiers = 5
        for t in 1...tiers {
            let f = Double(t) / Double(tiers)
            let y = H * 0.10 + (trussH - H * 0.10) * f
            let w = baseW * (1.0 - f) + topW * f
            b.addBox(center: SIMD3(0, y, 0), size: SIMD3(w * 1.08, H * 0.016, w * 1.08), slot: 0)
            // Glowing neon ring collar at alternating tiers (slot 2)
            if t % 2 == 0 {
                b.addBox(center: SIMD3(0, y + H * 0.018, 0), size: SIMD3(w * 1.14, H * 0.012, w * 1.14), slot: 2)
            }
        }

        // Giant Cantilevered Holographic Neon Display Screens (front + left/right vertical kanji-style banners, slot 1 + steel frame slot 0)
        let mainY = H * 0.54
        let screenW = H * 0.44
        let screenH = H * 0.25
        let screenZ = baseW * 0.56
        // Steel backframe + horizontal cantilever arms
        b.addBox(center: SIMD3(0, mainY, screenZ - 0.14), size: SIMD3(screenW * 1.08, screenH * 1.10, 0.16), slot: 0)
        b.addBox(center: SIMD3(0, mainY, screenZ), size: SIMD3(screenW, screenH, 0.08), slot: 1)
        // Bright neon top & bottom bezel strips framing the billboard (slot 2)
        b.addBox(center: SIMD3(0, mainY + screenH * 0.55, screenZ + 0.04), size: SIMD3(screenW * 1.06, H * 0.014, 0.08), slot: 2)
        b.addBox(center: SIMD3(0, mainY - screenH * 0.55, screenZ + 0.04), size: SIMD3(screenW * 1.06, H * 0.014, 0.08), slot: 2)

        // Vertical flanking cyber signage fins (+X and -X)
        for sx in [-1.0, 1.0] {
            let bx = sx * (baseW * 0.72)
            b.addBox(center: SIMD3(bx, H * 0.42, 0), size: SIMD3(0.10, H * 0.34, H * 0.11), slot: 1)
            b.addBox(center: SIMD3(bx + sx * 0.06, H * 0.42, 0), size: SIMD3(0.05, H * 0.36, 0.06), slot: 2)
        }

        // Upper communications deck, twin microwave radar drums & tall glowing spire antenna
        b.addBox(center: SIMD3(0, trussH + H * 0.02, 0), size: SIMD3(topW * 1.45, H * 0.04, topW * 1.45), slot: 0)
        b.addFrustumY(centerBottom: SIMD3(0, trussH + H * 0.04, 0), rBottom: H * 0.022, rTop: H * 0.006, height: H * 0.20, sides: 8, slot: 0)
        // Summit aviation beacon sphere (slot 2)
        b.addFrustumY(centerBottom: SIMD3(0, H * 0.98, 0), rBottom: H * 0.032, rTop: H * 0.032, height: H * 0.05, sides: 10, slot: 2)

        return try b.build()
    }
}
