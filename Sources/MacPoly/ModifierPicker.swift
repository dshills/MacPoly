import PolyCore
import SwiftUI

/// The button that opens the pictures of all modifiers.
struct AddModifierButton: View {
    let editor: DocumentEditorState
    let object: SceneObject

    var body: some View {
        Button("Add") { editor.areas.isChoosing.toggle() }
            .controlSize(.small)
            .fixedSize()
            .help("Add a modifier")
            .accessibilityIdentifier("macpoly.inspector.addModifier")
            .popover(isPresented: Binding(get: { editor.areas.isChoosing }, set: { editor.areas.isChoosing = $0 }), arrowEdge: .leading) { ModifierPicker(editor: editor, object: object) }
    }
}

/// Every modifier, shown by what it does.
struct ModifierPicker: View {
    let editor: DocumentEditorState
    let object: SceneObject
    @Environment(\.colorScheme) private var scheme
    @State private var search = ""

    private var found: [ModifierChoice.Family] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return ModifierChoice.families }
        return ModifierChoice.families.compactMap { family in
            let hits = family.choices.filter { "\($0.title) \($0.help) \($0.keywords)".localizedCaseInsensitiveContains(query) }
            return hits.isEmpty ? nil : .init(title: family.title, choices: hits)
        }
    }

    var body: some View {
        StudioPanelFrame("Add a Modifier", subtitle: "The original stays as it is. Change or remove a modifier at any time.", width: 432) {
            StudioSearchField(prompt: "Search, for example round, cable or snow", text: $search)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(found) { family in
                        VStack(alignment: .leading, spacing: 8) {
                            StudioCaption(family.title)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 5), spacing: 10) {
                                ForEach(family.choices) { choice in
                                    StudioTile(title: choice.title, key: "modifier.\(choice.id)", symbol: "square.stack.3d.down.right", height: 62,
                                               help: choice.help, lines: 2, backdrop: scheme == .light ? 0.34 : 0.055) { .mesh(choice.picture) } action: { add(choice) }
                                        .accessibilityIdentifier("macpoly.inspector.addModifier.\(choice.id)")
                                }
                            }
                        }
                    }
                    if found.isEmpty {
                        Text("Nothing matches “\(search)”.").font(.callout).foregroundStyle(.secondary).padding(.vertical, 12)
                    }
                }
            }
            .frame(maxHeight: 470)
        }
    }

    private func add(_ choice: ModifierChoice) {
        editor.areas.isChoosing = false
        do { editor.sharing.change(.addModifier(objectID: object.id, modifier: ModifierSpec(kind: try choice.make(editor, object))), in: editor) } catch {
            editor.reportTransientError("\(choice.title) could not be added: \(error.localizedDescription)")
        }
    }
}
