extension CommandRegistry {
    /// Bringing scenes in, from the command palette.
    func registerSceneFiles() {
        register(CommandDescriptor(id: "file.import", title: "Import…", category: "File",
                                   tooltip: "Brings in models, characters and animation from FBX, USD, Alembic, glTF, OBJ, STL and PLY files.",
                                   scope: .global, menuPath: "File > Import…")) { context in
            context.hasActivePreview ? .disabled(reason: "Apply or cancel the active preview first.") : .enabled
        }
        func motion(_ id: String, _ title: String, _ tooltip: String) {
            register(CommandDescriptor(id: "motion.\(id)", title: title, category: "Animation", tooltip: tooltip, scope: .viewport)) { context in
                if context.isReadOnly { return .disabled(reason: "Document is read-only. Save a copy to edit.") }
                if context.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview first.") }
                return context.selection.activeObjectID == nil ? .disabled(reason: "Select a shape first.") : .enabled
            }
        }
        motion("record", "Record Motion", "Stores how bones, shape keys and physics move the selected shape, so that it plays without them.")
        motion("open", "Play Motion File…", "Plays a PC2 or MDD file on the selected shape.")
        motion("save", "Save Motion File…", "Writes the motion of the selected shape to a PC2 or MDD file.")
        motion("remove", "Remove Recorded Motion", "Lets bones and shape keys move the selected shape again.")
    }
}
