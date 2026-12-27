import Foundation
import PolyCore

/// Commands of `AutomationRegistry` for the colors that a project shares.
enum AutomationPalette {
    static let fields: [String: Set<String>] = [
        "palette.get": [],
        "palette.edit": ["collect", "swatches", "looks", "look", "links", "fills", "remove"]
    ]

    static func perform(_ a: AutomationRegistry.Action, scene: DocumentSnapshot) throws -> AutomationAuthoring.Outcome? {
        switch a.op {
        case "palette.get": return .init(output: scene.paletteReport())
        case "palette.edit":
            var edit = PaletteEdit()
            (edit.collect, edit.remove, edit.look) = (a.collect ?? false, a.remove ?? false, a.look)
            (edit.colors, edit.looks, edit.links, edit.fills) = (a.swatches ?? [], a.looks ?? [], a.links ?? [], a.fills ?? [])
            guard !edit.isEmpty else { throw AutomationError("palette.edit: say what to change, such as look or swatches.") }
            do {
                let made = try edit.command(in: scene)
                return .init(output: ["notes": made.notes], command: made.command)
            } catch let error as PolyCoreError { throw AutomationError("palette.edit: \(error.localizedDescription)") }
        default: return nil
        }
    }
}
