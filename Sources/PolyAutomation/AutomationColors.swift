import Foundation
import PolyCore
import simd

/// Commands of `AutomationRegistry` that color a mesh without an image.
enum AutomationColors {
    static let fields: [String: Set<String>] = [
        "mesh.paintColors": ["id", "positions", "radius", "strength", "hardness", "color", "mode", "wholeFaces", "mirror", "faces", "paletteColor"],
        "mesh.fillColors": ["id", "color", "faces"]
    ]

    /// Nil when the command belongs to someone else.
    static func perform(_ a: AutomationRegistry.Action, scene: DocumentSnapshot, cancelled: () -> Bool) throws -> AutomationAuthoring.Outcome? {
        guard fields[a.op] != nil else { return nil }
        guard let id = a.id, scene.objects[id]?.kind.meshData != nil else { throw AutomationError("\(a.op): 'id' must name an existing mesh object.") }
        let faces = a.faces.map { Set($0.map { UInt64(max(0, $0)) }) }
        func color() throws -> SIMD3<Double>? {
            guard let c = a.color else { return nil }
            guard c.count == 3 else { throw AutomationError("\(a.op): 'color' needs red, green and blue from 0 to 1, linear.") }
            return SIMD3(c[0], c[1], c[2])
        }
        do {
            if a.op == "mesh.fillColors" {
                guard let color = try color() else { throw AutomationError("\(a.op): 'color' needs red, green and blue from 0 to 1, linear.") }
                return .init(command: try ColorPainting.fill([id], color: color, faces: faces, in: scene))
            }
            guard let mode = ColorBrush.Mode(rawValue: a.mode ?? "paint") else { throw AutomationError("\(a.op): 'mode' must be paint, erase or smooth.") }
            var brush = ColorBrush(radius: a.radius ?? 0, strength: a.strength ?? 1, hardness: a.hardness ?? 0.5, mode: mode,
                                   wholeFaces: a.wholeFaces ?? false, mirrored: a.mirror ?? false)
            if let name = a.paletteColor {
                guard a.color == nil, let slot = scene.palette?.swatch(named: name)?.slot, let color = scene.paletteColor(named: name) else {
                    throw AutomationError("\(a.op): 'paletteColor' must name a color of the palette, without 'color'.")
                }
                (brush.color, brush.paletteSlot) = (color, slot)
            } else if let color = try color() { brush.color = color } else if mode == .paint { throw AutomationError("\(a.op): 'color' is needed to paint.") }
            let places = try AutomationRegistry.positions(a.positions, cancelled: cancelled)
            let made = try ColorPainting.stroke([id], through: places, brush: brush, faces: faces, in: scene, isCancelled: cancelled)
            return .init(output: ["corners": made.corners], command: made.command)
        } catch let error as PolyCoreError { throw AutomationError("\(a.op): \(error.localizedDescription)") }
    }
}
