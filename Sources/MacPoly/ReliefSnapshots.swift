#if DEBUG
import Foundation
import PolyCore
import simd

/// Interface pictures of the hint for bumps that are inside out. "bumps-turned" presses its button first, and
/// "bumps-sign" keeps the Images section closed, so that only the sign on its title shows.
@MainActor
extension InterfacePicture {
    private static func dented(_ controller: StudioWindowController, turned: Bool = false, open: Bool = true) async throws {
        UserPreferences.shared.defaults.set(open, forKey: "macpoly.section.open.Images")
        for closed in ["Color and Finish", "Ready-Made Looks"] { UserPreferences.shared.defaults.set(false, forKey: "macpoly.section.open.\(closed)") }
        let (state, ids) = try await pine(controller)
        // A grid of studs with green pointing up, as in most downloads.
        let side = 256
        let pixels = (0..<side * side).flatMap { i -> [UInt8] in
            let x = (Double(i % 64) + 0.5) / 32 - 1, y = 1 - (Double(i / side % 64) + 0.5) / 32, r = (x * x + y * y).squareRoot()
            let d: SIMD3<Double> = r < 0.7 ? [x, y, (1 - r * r).squareRoot()] : [0, 0, 1]
            return [d.x, d.y, d.z].map { UInt8((($0 + 1) / 2 * 255).rounded()) } + [255]
        }
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: side, height: side, isSRGB: false, preserveAlpha: false).get()
        let image = PolyCore.ImageResource(name: "Studs", format: .png, width: side, height: side, encodedBytes: png)
        let material = MaterialResource(name: "Studded Stone", roughnessFactor: 0.45, normalTexture: TextureBinding(imageID: image.id))
        guard let stone = ids["Stone"] else { return }
        _ = state.commit(.batch(commands: [.addImage(image: image), .createMaterial(material: material), .assignMaterial(objectID: stone, slotIndex: 0, materialID: material.id)], label: "Studs"))
        _ = state.commit(.selectObjects(ids: [stone]))
        if turned { _ = state.commit(try state.snapshot.turningRelief(of: material.id)) }
        // The pine comes with the color brush in hand, which shows the paint panel.
        state.setTexturePaintMode(false)
        controller.chrome.surfaceTask = .materials
        try await Task.sleep(for: .seconds(1))
    }

    static var reliefHints: [InterfacePicture] {
        func shot(_ name: String, light: Bool = false, turned: Bool = false, open: Bool = true) -> InterfacePicture {
            InterfacePicture(name, size: NSSize(width: 1500, height: 1100), appearance: light ? .light : .dark, settle: 1500, stage: .uvMaterials, surface: .materials) {
                try await dented($0, turned: turned, open: open)
            }
        }
        return [shot("bumps-inside-out"), shot("bumps-inside-out-light", light: true), shot("bumps-turned", turned: true),
                shot("bumps-sign", open: false), shot("bumps-sign-light", light: true, open: false)]
    }
}
#endif
