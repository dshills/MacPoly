import PolyCore
import SwiftUI

/// Lets a color setting of geometry nodes follow a color of the project's palette. Shown only when there is a palette.
struct GeometryPaletteMenu: View {
    let input: GeometryGraphInput
    let graph: GeometryNodeGraph
    let objectID: ObjectID
    let editor: DocumentEditorState

    var body: some View {
        if input.kind == .color, let palette = editor.snapshot.palette, !palette.colors.isEmpty {
            let slot = graph.inputColors[input.id], name = palette.colors.first { $0.slot == slot }?.name
            Menu {
                Section("Follow the Palette") {
                    ForEach(palette.colors, id: \.slot) { swatch in
                        Toggle(isOn: Binding(get: { swatch.slot == slot }, set: { _ in follow(swatch.slot) })) {
                            Label { Text(swatch.name) } icon: { if let paint = palette.paint(slot: swatch.slot) { Image(nsImage: Self.dot(paint.color)) } }
                        }
                    }
                }
                if slot != nil {
                    Divider()
                    Button("Stop Following") { stop() }
                }
            } label: {
                // The panel has no room for the name of the color. The tooltip and the menu tell it.
                Image(systemName: name == nil ? "paintpalette" : "paintpalette.fill").foregroundStyle(name == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
                    // On the symbol, because a menu passes on the name of its symbol and not its own.
                    .accessibilityLabel(name.map { "\(input.name) follows \($0)" } ?? "Palette color for \(input.name)")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help(name.map { "\(input.name) follows ‘\($0)’ in the palette" } ?? "Let \(input.name) follow a color of the palette")
            .accessibilityIdentifier("macpoly.inspector.geometryNodes.palette.\(input.id)")
        }
    }

    private func follow(_ slot: Int) { PaletteActions.run(editor) { try $0.followingPaletteColor(slot, input: input.id, of: objectID) } }

    /// The color stays.
    private func stop() {
        PaletteActions.run(editor) { scene in
            guard var graph = scene.objects[objectID]?.kind.meshData?.geometryGraph else { throw PolyCoreError.objectNotFound(objectID) }
            graph.inputColors[input.id] = nil
            return .setGeometryGraph(objectID: objectID, graph: graph)
        }
    }

    private static func dot(_ linear: SIMD3<Double>) -> NSImage {
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { frame in
            NSColor(Color(.sRGBLinear, red: linear.x, green: linear.y, blue: linear.z)).setFill()
            NSBezierPath(ovalIn: frame.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}
