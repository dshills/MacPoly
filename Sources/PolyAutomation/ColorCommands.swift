extension CommandRegistry {
    /// Colors that shapes carry themselves, for command search.
    func registerColors() {
        for (id, title, tooltip) in [
            ("colors.paint", "Paint Colors on Points and Faces", "Color the shape itself, without images or unwrapping. Run again to stop."),
            ("colors.fill", "Fill Shape with the Paint Color", "Gives the selected shapes one color."),
            ("colors.fillFaces", "Fill Selected Faces with the Paint Color", "Gives the faces selected in Edit mode one color."),
            ("palette.collect", "Collect Palette from Project", "Gathers the plain materials and painted colors into one shared palette. Nothing changes its look."),
            ("palette.nextLook", "Next Palette Look", "Changes the whole project to the next look of its palette, such as from Summer to Winter.")
        ] {
            register(CommandDescriptor(id: id, title: title, category: "Paint", tooltip: tooltip, scope: .viewport)) { context in
                if context.isReadOnly { return .disabled(reason: "Document is read-only. Save a copy to edit.") }
                return context.hasActivePreview ? .disabled(reason: "Apply or cancel the active preview first.") : .enabled
            }
        }
    }
}
