import Foundation
import simd
import PolyGeometry

// ============================================================================
// V6.3 Cyberpunk Metropolis Generators (25 Built-In 3D Metal Shaders Milestone!)
// Watertight, manifold Anti-Gravity Hover-Bike & Neo-Tokyo Street Ramen Kiosk
// ============================================================================

public enum CyberpunkMetropolisGenerators {

    /// Generates a watertight, manifold 3-slot Akira / Blade-Runner Anti-Gravity Hover-Bike resting with repulsor housings at Y = 0, nose facing +Z.
    /// - Slot 0: Aerodynamic swept twin-prong nose cowling, sculptural side intake pods, rear tail fairing & windscreen canopy.
    /// - Slot 1: Dark titanium chassis spine, rider saddle, handlebars, footpegs & twin rear thruster nozzles.
    /// - Slot 2: Underside front & rear anti-grav repulsor rings, LED headlight blade, side light strips & twin plasma exhaust cores.
    public static func hoverBike(
        length: Double = 2.65,
        width: Double = 0.86
    ) throws -> MeshHandle {
        let L = max(1.2, min(length, 8.0))
        let W = max(0.42, min(width, 3.0))
        let H = L * 0.38
        let halfL = L * 0.5
        let halfW = W * 0.5

        var mb = SmoothMeshBuilder()

        // 1. Central Chassis Spine & Underside Anti-Gravity Repulsor Turbine Discs (Slots 1 & 2)
        mb.appendBox(center: SIMD3(0, H * 0.34, 0.0), size: SIMD3(W * 0.44, H * 0.28, L * 0.72), slot: 1)
        // Front & Rear Anti-Grav Repulsor Housings resting at Y = 0
        for zPos in [halfL * 0.52, -halfL * 0.56] {
            mb.appendCylinder(p0: SIMD3(0, 0.04, zPos), p1: SIMD3(0, H * 0.22, zPos), r0: W * 0.36, r1: W * 0.32, sides: 20, slot: 1)
            mb.appendCylinder(p0: SIMD3(0, 0.00, zPos), p1: SIMD3(0, 0.045, zPos), r0: W * 0.28, r1: W * 0.30, sides: 20, slot: 2)
        }

        // 2. Sleek Swept Akira-Style Front Nose Fairing, Twin Front Prong Forks & Windscreen Canopy (Slot 0)
        // Twin swept aerodynamic front stabilizer blades extending to +halfL
        for sign in [-1.0, 1.0] {
            mb.appendBox(center: SIMD3(sign * halfW * 0.58, H * 0.42, halfL * 0.58), size: SIMD3(W * 0.24, H * 0.22, L * 0.42), slot: 0)
            // Tapered nose tips
            mb.appendCylinder(
                p0: SIMD3(sign * halfW * 0.58, H * 0.42, halfL * 0.78),
                p1: SIMD3(sign * halfW * 0.52, H * 0.38, halfL * 1.00),
                r0: W * 0.11, r1: W * 0.03, sides: 10, slot: 0
            )
            // Side sculptural turbo-intake cowling pods flanking the rider
            mb.appendBox(center: SIMD3(sign * halfW * 0.76, H * 0.46, 0.02 * L), size: SIMD3(W * 0.28, H * 0.32, L * 0.46), slot: 0)
            // Razor-thin glowing cyber side accent light strips (Slot 2)
            mb.appendBox(center: SIMD3(sign * halfW * 0.91, H * 0.48, 0.04 * L), size: SIMD3(0.025, H * 0.055, L * 0.36), slot: 2)
            // Swept handlebars & footpegs (Slot 1)
            mb.appendCylinder(
                p0: SIMD3(sign * halfW * 0.22, H * 0.78, halfL * 0.24),
                p1: SIMD3(sign * halfW * 0.96, H * 0.76, halfL * 0.10),
                r0: 0.022, r1: 0.026, sides: 10, slot: 1
            )
            mb.appendCylinder(
                p0: SIMD3(sign * halfW * 0.45, H * 0.22, -halfL * 0.04),
                p1: SIMD3(sign * halfW * 0.88, H * 0.22, -halfL * 0.04),
                r0: 0.018, r1: 0.018, sides: 8, slot: 1
            )
        }
        // Central nose cowl bridge + sloped windscreen fairing + glowing LED headlight blade
        mb.appendBox(center: SIMD3(0, H * 0.54, halfL * 0.34), size: SIMD3(W * 0.62, H * 0.28, L * 0.34), slot: 0)
        mb.appendCylinder(
            p0: SIMD3(0, H * 0.66, halfL * 0.42),
            p1: SIMD3(0, H * 0.92, halfL * 0.14),
            r0: W * 0.28, r1: W * 0.16, sides: 12, slot: 0
        )
        mb.appendBox(center: SIMD3(0, H * 0.52, halfL * 0.53), size: SIMD3(W * 0.52, H * 0.07, 0.06), slot: 2)

        // 3. Sculpted Rider Saddle, Swept Tail Cowling & Twin Rear Plasma Ion Thrusters (Slots 0, 1, 2)
        mb.appendBox(center: SIMD3(0, H * 0.56, -halfL * 0.14), size: SIMD3(W * 0.42, H * 0.16, L * 0.34), slot: 1)
        mb.appendBox(center: SIMD3(0, H * 0.66, -halfL * 0.52), size: SIMD3(W * 0.50, H * 0.24, L * 0.36), slot: 0)
        // Twin Rear Plasma Exhaust Nozzles & Blazing Ion Cores
        for sign in [-1.0, 1.0] {
            let tx = sign * halfW * 0.34
            mb.appendCylinder(p0: SIMD3(tx, H * 0.44, -halfL * 0.58), p1: SIMD3(tx, H * 0.44, -halfL * 0.96), r0: W * 0.16, r1: W * 0.14, sides: 16, slot: 1)
            mb.appendCylinder(p0: SIMD3(tx, H * 0.44, -halfL * 0.92), p1: SIMD3(tx, H * 0.44, -halfL * 0.99), r0: W * 0.11, r1: W * 0.10, sides: 16, slot: 2)
        }
        // Horizontal tail brake light bar (Slot 2)
        mb.appendBox(center: SIMD3(0, H * 0.72, -halfL * 0.71), size: SIMD3(W * 0.44, H * 0.055, 0.04), slot: 2)

        return try mb.buildRequiringNormals()
    }

    /// Generates a watertight, manifold 3-slot Neo-Tokyo Cyberpunk Street Ramen & Holographic Kiosk Stall resting on Y = 0, facing +Z.
    /// - Slot 0: Composite street kiosk enclosure, wide serving counter, side walls & rear menu backing.
    /// - Slot 1: Cantilevered corrugated metal rain awning, roof support struts, exhaust chimney & 3 chrome pedestal bar stools.
    /// - Slot 2: Glowing neon overhead street-signage boards, counter under-glow strip & 4 hanging glowing street-stall lanterns.
    public static func cyberKiosk(
        width: Double = 3.8,
        height: Double = 3.2,
        depth: Double = 2.0
    ) throws -> MeshHandle {
        let W = max(2.0, min(width, 10.0))
        let H = max(2.2, min(height, 8.0))
        let D = max(1.2, min(depth, 5.0))
        let halfW = W * 0.5
        let halfD = D * 0.5
        let counterH = 1.02

        var mb = SmoothMeshBuilder()

        // 1. Kiosk Stall Enclosure, Wide Serving Counter & Rear Menu Wall (Slot 0)
        mb.appendBox(center: SIMD3(0, H * 0.5, -halfD * 0.86), size: SIMD3(W, H, 0.24), slot: 0)
        for sign in [-1.0, 1.0] {
            mb.appendBox(center: SIMD3(sign * (halfW - 0.10), H * 0.5, -halfD * 0.15), size: SIMD3(0.20, H, D * 0.72), slot: 0)
        }
        // Lower front stall bulkhead + cantilevered wide serving counter slab
        mb.appendBox(center: SIMD3(0, counterH * 0.48, halfD * 0.34), size: SIMD3(W - 0.24, counterH * 0.96, 0.22), slot: 0)
        mb.appendBox(center: SIMD3(0, counterH, halfD * 0.42), size: SIMD3(W * 0.96, 0.08, 0.62), slot: 0)
        // Glowing neon counter under-lip LED strip (Slot 2)
        mb.appendBox(center: SIMD3(0, counterH - 0.06, halfD * 0.66), size: SIMD3(W * 0.90, 0.035, 0.04), slot: 2)

        // 2. Corrugated Cantilevered Metal Roof Awning, Exhaust Chimney & 3 Chrome Bar Stools (Slot 1)
        mb.appendBox(center: SIMD3(0, H - 0.08, halfD * 0.14), size: SIMD3(W * 1.12, 0.14, D * 1.32), slot: 1)
        // Diagonal metal awning support struts
        for sign in [-1.0, 1.0] {
            mb.appendCylinder(
                p0: SIMD3(sign * (halfW - 0.14), H * 0.68, halfD * 0.24),
                p1: SIMD3(sign * (halfW - 0.14), H - 0.12, halfD * 0.72),
                r0: 0.028, r1: 0.028, sides: 8, slot: 1
            )
        }
        // Industrial stainless kitchen exhaust vent chimney rising from roof
        mb.appendCylinder(p0: SIMD3(halfW * 0.55, H - 0.05, -halfD * 0.35), p1: SIMD3(halfW * 0.55, H + 0.95, -halfD * 0.35), r0: 0.14, r1: 0.14, sides: 14, slot: 1)
        mb.appendCylinder(p0: SIMD3(halfW * 0.55, H + 0.90, -halfD * 0.35), p1: SIMD3(halfW * 0.55, H + 1.05, -halfD * 0.35), r0: 0.22, r1: 0.04, sides: 14, slot: 1)

        // Three Chrome Pedestal Street Bar Stools in front of the counter!
        for i in -1...1 {
            let sx = Double(i) * (W * 0.28)
            let sz = halfD * 1.02
            mb.appendCylinder(p0: SIMD3(sx, 0.0, sz), p1: SIMD3(sx, 0.04, sz), r0: 0.19, r1: 0.16, sides: 14, slot: 1)
            mb.appendCylinder(p0: SIMD3(sx, 0.04, sz), p1: SIMD3(sx, 0.68, sz), r0: 0.032, r1: 0.032, sides: 12, slot: 1)
            mb.appendCylinder(p0: SIMD3(sx, 0.68, sz), p1: SIMD3(sx, 0.74, sz), r0: 0.18, r1: 0.18, sides: 16, slot: 0)
        }

        // 3. Overhead Glowing Neon Signage Billboard, Vertical Side Neon Blade & 4 Hanging Street Lanterns (Slot 2)
        // Main roof neon fascia signbox
        mb.appendBox(center: SIMD3(0, H + 0.42, halfD * 0.72), size: SIMD3(W * 0.92, 0.64, 0.12), slot: 1)
        mb.appendBox(center: SIMD3(0, H + 0.42, halfD * 0.79), size: SIMD3(W * 0.84, 0.50, 0.04), slot: 2)
        // Tall vertical cyberpunk blade sign projecting off the left side
        mb.appendBox(center: SIMD3(-halfW - 0.36, H * 0.74, halfD * 0.48), size: SIMD3(0.46, H * 0.66, 0.10), slot: 1)
        mb.appendBox(center: SIMD3(-halfW - 0.36, H * 0.74, halfD * 0.54), size: SIMD3(0.36, H * 0.58, 0.04), slot: 2)
        // 4 Hanging Glowing Street-Stall Chochin Paper Lanterns under the front eaves!
        for i in 0..<4 {
            let lx = (-0.36 + Double(i) * 0.24) * W
            let lz = halfD * 0.66
            mb.appendCylinder(p0: SIMD3(lx, H - 0.14, lz), p1: SIMD3(lx, H - 0.36, lz), r0: 0.012, r1: 0.012, sides: 6, slot: 1)
            mb.appendCylinder(p0: SIMD3(lx, H - 0.64, lz), p1: SIMD3(lx, H - 0.34, lz), r0: 0.11, r1: 0.11, sides: 12, slot: 2)
        }
        // Illuminated interior rear menu board
        mb.appendBox(center: SIMD3(0, counterH + 1.05, -halfD * 0.72), size: SIMD3(W * 0.68, 0.72, 0.04), slot: 2)

        return try mb.buildRequiringNormals()
    }
}
