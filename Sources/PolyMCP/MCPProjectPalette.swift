import Foundation
import PolyCore

/// The colors that a whole project shares, in one call.
extension MCPToolRegistry {
    static let projectPaletteSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let color = S.string("Color such as #6b4a2f."), roughness = S.number("0 to 1."), metallic = S.number("0 to 1.")
        return [MCPToolSchema(
            name: "project_palette",
            description: "Named colors that a whole project shares, with looks such as Summer, Winter and Night. Choosing a look changes every material and painted point that follows the palette, in one undo step, and going back is exact. "
                + "Call it without settings to read the palette. One call can make the palette, add looks and colors, link materials, paint objects and choose the look. "
                + "collect makes a palette from what the project shows now. New figures from character_add take the colors named Skin, Hair, Top, Bottom, Shoes and Eyes. mesh_paint_colors can paint with a color by name.",
            inputSchema: S.object(properties: [
                "collect": S.boolean("Gather the plain materials and painted colors of the project into the palette. They keep their look and follow the palette from then on."),
                "looks": S.array(items: S.object(properties: [
                    "name": S.string("Name of the look. A new name adds a look."), "like": S.string("For a new look: the look to start from. Default the one that shows."),
                    "rename": S.string("A new name."), "remove": S.boolean("Take this look away.")
                ], required: ["name"]), description: "Looks to add or change. They are handled before the colors."),
                "look": S.string("The look that the project shows from now on."),
                "colors": S.array(items: S.object(properties: [
                    "name": S.string("Name of the color, such as Roof. A new name adds a color."),
                    "color": S.string("Color such as #6b4a2f. A new color gets it in every look, an existing one in the look that shows."),
                    "roughness": S.number("0 to 1, for materials. Default 0.8."), "metallic": S.number("0 to 1, for materials. Default 0."),
                    "looks": S.array(items: S.object(properties: ["look": S.string("Name of the look."), "color": color, "roughness": roughness, "metallic": metallic], required: ["look"]),
                                     description: "What this color is in single looks."),
                    "rename": S.string("A new name."), "remove": S.boolean("Take this color away. What followed it keeps its present color.")
                ], required: ["name"]), description: "Colors to add or change."),
                "links": S.array(items: S.object(properties: [
                    "material": S.string("Material name or UUID."), "color": S.string("Name of the palette color to follow. Leave out to let the material go.")
                ], required: ["material"]), description: "Materials that follow a color. They take its color, roughness and metal."),
                "fills": S.array(items: S.object(properties: [
                    "object": S.string("Mesh object name or UUID."), "color": S.string("Name of the palette color."),
                    "faces": S.array(items: .object(["type": .string("integer")]), description: "Only these face IDs. Default the whole mesh.")
                ], required: ["object", "color"]), description: "Meshes or faces to paint with a palette color, on their points."),
                "remove": S.boolean("Remove the whole palette. Everything keeps the colors it has.")
            ]))]
    }()

    func handleProjectPalette(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func fail(_ message: String) -> MCPToolError { MCPToolError(code: "PALETTE_REFUSED", message: message + " Nothing was changed.") }
        let args = args.filter { !$0.value.isNull }
        if let schema = Self.projectPaletteSchemas.first?.inputSchema, let problem = Self.mistyped(.object(args), schema, "arguments") { throw fail(problem) }
        let scene = await host.readSnapshot()
        var notes = [String]()
        if !args.isEmpty {
            do {
                let edit = try JSONDecoder().decode(PaletteEdit.self, from: JSONEncoder().encode(JSONValue.object(args)))
                guard !edit.isEmpty else { throw fail("Say what to change, or leave out every setting to read the palette.") }
                let made = try edit.command(in: scene)
                notes = made.notes
                _ = try await host.applyCommand(made.command, label: made.command.undoLabel)
            } catch let error as PolyCoreError { throw fail(error.localizedDescription) }
            catch let error as DecodingError { throw fail("A setting is missing or has the wrong kind of value. \(error.localizedDescription)") }
        }
        var report = await host.readSnapshot().paletteReport()
        if !notes.isEmpty { report["notes"] = notes }
        return .json(try JSONDecoder().decode(JSONValue.self, from: JSONSerialization.data(withJSONObject: report)))
    }
}
