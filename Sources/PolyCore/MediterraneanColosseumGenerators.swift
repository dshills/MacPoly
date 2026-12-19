import Foundation
import simd

/// V8.1 Classical Monumental & Tropical Coral-Atoll Architecture Generators
/// - `romanTriumphalArch`: Monumental triple-bay Roman triumphal arch (Arch of Constantine / Arc de Triomphe) with engaged fluted columns, sculpted attic cornice & gilded bronze quadriga crown.
/// - `polynesianOverwaterBungalow`: Bora Bora / Maldives crystal-lagoon overwater resort villa raised on hardwood pilings with cantilevered sun deck, steep woven palm-thatch hipped roof & glowing warm interior.
public enum TropicalClassicalGenerators {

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

        mutating func addCylinder(center: SIMD3<Double>, yBottom: Double, yTop: Double, rBottom: Double, rTop: Double, sides: Int, slot: UInt32) {
            let n = max(6, sides)
            let base = positions.count
            for i in 0..<n {
                let ang = Double(i) / Double(n) * 2.0 * .pi
                positions.append(SIMD3(center.x + cos(ang) * rBottom, yBottom, center.z + sin(ang) * rBottom))
            }
            for i in 0..<n {
                let ang = Double(i) / Double(n) * 2.0 * .pi
                positions.append(SIMD3(center.x + cos(ang) * rTop, yTop, center.z + sin(ang) * rTop))
            }
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([base + i, base + next, base + n + next, base + n + i])
                faceSlots.append(slot)
            }
            let botC = positions.count
            positions.append(SIMD3(center.x, yBottom, center.z))
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([botC, base + next, base + i])
                faceSlots.append(slot)
            }
            let topC = positions.count
            positions.append(SIMD3(center.x, yTop, center.z))
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([topC, base + n + i, base + n + next])
                faceSlots.append(slot)
            }
        }

        mutating func addHippedThatchRoof(center: SIMD3<Double>, width: Double, depth: Double, ridgeLen: Double, height: Double, slot: UInt32) {
            let hx = width * 0.5
            let hz = depth * 0.5
            let hr = min(hx * 0.72, ridgeLen * 0.5)
            let y0 = center.y
            let y1 = center.y + height
            let b = positions.count
            positions.append(contentsOf: [
                SIMD3(center.x - hx, y0, center.z - hz), // 0 back-left
                SIMD3(center.x + hx, y0, center.z - hz), // 1 back-right
                SIMD3(center.x + hx, y0, center.z + hz), // 2 front-right
                SIMD3(center.x - hx, y0, center.z + hz), // 3 front-left
                SIMD3(center.x - hr, y1, center.z),      // 4 left ridge
                SIMD3(center.x + hr, y1, center.z)       // 5 right ridge
            ])
            faces.append(contentsOf: [
                [b+3, b+2, b+5, b+4], // front slope
                [b+1, b+0, b+4, b+5], // back slope
                [b+0, b+3, b+4],      // left hip
                [b+2, b+1, b+5],      // right hip
                [b+0, b+1, b+2, b+3]  // soffit bottom
            ])
            for _ in 0..<5 { faceSlots.append(slot) }
        }

        func build(maxSlot: UInt32) throws -> MeshHandle {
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
                for slotIdx in UInt32(0)...maxSlot {
                    let matching = zip(faceIDs, faceSlots).compactMap { $0.1 == slotIdx ? $0.0 : nil }
                    if !matching.isEmpty {
                        mesh = try mesh.setFaceAttributes(faceIDs: matching, materialSlot: slotIdx).get().mesh
                    }
                }
            }
            return mesh
        }
    }

    /// Monumental Triple-Bay Roman Triumphal Arch (material slots: 0=marbleStone, 1=goldLeafAccent, 2=lanternGlow).
    public static func romanTriumphalArch(width: Double = 11.5, height: Double = 9.2) throws -> MeshHandle {
        let w = max(6.0, min(width, 28.0))
        let h = max(5.0, min(height, 22.0))
        let d = w * 0.30
        var b = Builder()

        // 4 Monumental marble piers forming 1 grand central triumphal portal + 2 flanking side portals
        let pierXs = [-w * 0.43, -w * 0.165, w * 0.165, w * 0.43]
        let pierW = w * 0.14
        let entabY = h * 0.68
        for px in pierXs {
            // High stepped pedestal plinth
            b.addBox(center: SIMD3(px, h * 0.08, 0), size: SIMD3(pierW * 1.24, h * 0.16, d * 1.20), slot: 0)
            // Main pier shaft
            b.addBox(center: SIMD3(px, h * 0.42, 0), size: SIMD3(pierW, h * 0.54, d), slot: 0)
            // Engaged front & back Corinthian columns
            b.addCylinder(center: SIMD3(px, 0, d * 0.56), yBottom: h * 0.16, yTop: entabY - 0.18, rBottom: pierW * 0.22, rTop: pierW * 0.18, sides: 10, slot: 0)
            b.addCylinder(center: SIMD3(px, 0, -d * 0.56), yBottom: h * 0.16, yTop: entabY - 0.18, rBottom: pierW * 0.22, rTop: pierW * 0.18, sides: 10, slot: 0)
            // Gilded capital blocks
            b.addBox(center: SIMD3(px, entabY - 0.12, d * 0.56), size: SIMD3(pierW * 0.56, 0.24, pierW * 0.56), slot: 1)
            b.addBox(center: SIMD3(px, entabY - 0.12, -d * 0.56), size: SIMD3(pierW * 0.56, 0.24, pierW * 0.56), slot: 1)
        }

        // Upper spandrel lintels bridging the side bays (lower) and grand central bay (higher)
        let sideSpanY = h * 0.50
        for sideSign in [-1.0, 1.0] {
            let sx = sideSign * w * 0.297
            b.addBox(center: SIMD3(sx, sideSpanY + (entabY - sideSpanY) * 0.5, 0), size: SIMD3(w * 0.16, entabY - sideSpanY, d), slot: 0)
            // Gilded bronze laurel medallion above side arch
            b.addBox(center: SIMD3(sx, sideSpanY + (entabY - sideSpanY) * 0.5, d * 0.52), size: SIMD3(w * 0.08, w * 0.08, 0.14), slot: 1)
        }
        // Central grand archway upper spandrel
        let mainArchTop = h * 0.60
        b.addBox(center: SIMD3(0, mainArchTop + (entabY - mainArchTop) * 0.5, 0), size: SIMD3(w * 0.22, entabY - mainArchTop, d), slot: 0)

        // Full-width protruding Roman cornice + sculpted Attic inscription story + upper crown cornice
        b.addBox(center: SIMD3(0, entabY + h * 0.035, 0), size: SIMD3(w * 1.06, h * 0.07, d * 1.32), slot: 0)
        b.addBox(center: SIMD3(0, entabY + h * 0.16, 0), size: SIMD3(w * 0.96, h * 0.20, d * 1.06), slot: 0)
        // Gilded bronze dedicatory inscription plaque centered on the Attic
        b.addBox(center: SIMD3(0, entabY + h * 0.16, d * 0.55), size: SIMD3(w * 0.42, h * 0.13, 0.12), slot: 1)
        b.addBox(center: SIMD3(0, entabY + h * 0.28, 0), size: SIMD3(w * 1.04, h * 0.055, d * 1.24), slot: 0)

        // Gilded Bronze Imperial Quadriga / Victory Chariot Trophy crowning the summit!
        let roofY = entabY + h * 0.308
        b.addBox(center: SIMD3(0, roofY + h * 0.035, 0), size: SIMD3(w * 0.30, h * 0.07, d * 0.65), slot: 0)
        b.addBox(center: SIMD3(0, roofY + h * 0.12, 0), size: SIMD3(w * 0.18, h * 0.12, d * 0.38), slot: 1)
        for hx in [-0.11, -0.04, 0.04, 0.11] {
            b.addBox(center: SIMD3(hx * w, roofY + h * 0.13, d * 0.24), size: SIMD3(w * 0.036, h * 0.14, d * 0.20), slot: 1)
        }
        // Subtle warm uplight sconces flanking the central portal
        b.addBox(center: SIMD3(-w * 0.10, h * 0.28, d * 0.52), size: SIMD3(0.22, 0.42, 0.16), slot: 2)
        b.addBox(center: SIMD3( w * 0.10, h * 0.28, d * 0.52), size: SIMD3(0.22, 0.42, 0.16), slot: 2)

        return try b.build(maxSlot: 2)
    }

    /// Bora Bora / Maldives Crystal-Lagoon Overwater Bungalow Villa (material slots: 0=teakTimber, 1=wovenThatchRoof, 2=warmInteriorGlow).
    public static func polynesianOverwaterBungalow(width: Double = 5.4, depth: Double = 6.2) throws -> MeshHandle {
        let w = max(3.4, min(width, 12.0))
        let d = max(3.8, min(depth, 14.0))
        var b = Builder()

        // 1. Hardwood lagoon pilings rising cleanly out of Y = -0.8 water bed up to deck height Y = 1.25
        let deckY = 1.25
        for px in [-w * 0.42, 0.0, w * 0.42] {
            for pz in [-d * 0.42, 0.0, d * 0.42] {
                b.addCylinder(center: SIMD3(px, 0, pz), yBottom: -0.85, yTop: deckY, rBottom: 0.14, rTop: 0.13, sides: 8, slot: 0)
            }
        }

        // 2. Cantilevered sun-bleached teak timber deck + lower swim platform step + lagoon ladder
        b.addBox(center: SIMD3(0, deckY + 0.10, 0), size: SIMD3(w, 0.20, d), slot: 0)
        // Lower swim deck cantilevered at front (+Z)
        b.addBox(center: SIMD3(0, 0.45, d * 0.56), size: SIMD3(w * 0.62, 0.16, d * 0.22), slot: 0)
        // Timber deck railings on left & right sides
        for sx in [-1.0, 1.0] {
            b.addBox(center: SIMD3(sx * (w * 0.47), deckY + 0.85, d * 0.26), size: SIMD3(0.10, 0.09, d * 0.46), slot: 0)
            for rz in stride(from: d * 0.06, through: d * 0.46, by: d * 0.13) {
                b.addBox(center: SIMD3(sx * (w * 0.47), deckY + 0.50, rz), size: SIMD3(0.09, 0.72, 0.09), slot: 0)
            }
        }

        // 3. Bungalow Villa Walls + Glowing Warm Amber Panoramic Glass Doors facing +Z lagoon!
        let cabinW = w * 0.78
        let cabinD = d * 0.56
        let cabinZ = -d * 0.14
        let wallH = 2.35
        b.addBox(center: SIMD3(0, deckY + 0.20 + wallH * 0.5, cabinZ), size: SIMD3(cabinW, wallH, cabinD), slot: 0)
        // Wide glowing resort glass facade on front & side windows
        b.addBox(center: SIMD3(0, deckY + 0.20 + wallH * 0.48, cabinZ + cabinD * 0.5 + 0.04), size: SIMD3(cabinW * 0.74, wallH * 0.72, 0.08), slot: 2)
        b.addBox(center: SIMD3(-cabinW * 0.5 - 0.04, deckY + 0.20 + wallH * 0.52, cabinZ), size: SIMD3(0.08, wallH * 0.55, cabinD * 0.56), slot: 2)
        b.addBox(center: SIMD3( cabinW * 0.5 + 0.04, deckY + 0.20 + wallH * 0.52, cabinZ), size: SIMD3(0.08, wallH * 0.55, cabinD * 0.56), slot: 2)

        // Two teak veranda columns supporting the overhanging front thatch porch eaves
        for sx in [-1.0, 1.0] {
            b.addCylinder(center: SIMD3(sx * cabinW * 0.46, 0, cabinZ + cabinD * 0.5 + 1.05), yBottom: deckY + 0.18, yTop: deckY + 0.20 + wallH, rBottom: 0.11, rTop: 0.10, sides: 8, slot: 0)
        }

        // 4. Steep Sculpted Polynesian Woven Palm-Thatch Hipped Roof with Deep Overhanging Eaves!
        let roofBaseY = deckY + 0.12 + wallH
        b.addHippedThatchRoof(
            center: SIMD3(0, roofBaseY, cabinZ + 0.35),
            width: w * 1.12,
            depth: d * 0.86,
            ridgeLen: w * 0.46,
            height: 2.45,
            slot: 1
        )
        // Carved timber ridge cap beam crowning the thatch roof
        b.addBox(center: SIMD3(0, roofBaseY + 2.46, cabinZ + 0.35), size: SIMD3(w * 0.50, 0.16, 0.18), slot: 0)

        // Two sun loungers on the front teak deck
        for sx in [-1.0, 1.0] {
            b.addBox(center: SIMD3(sx * w * 0.23, deckY + 0.36, d * 0.31), size: SIMD3(0.75, 0.22, 1.45), slot: 1)
        }

        return try b.build(maxSlot: 2)
    }
}
