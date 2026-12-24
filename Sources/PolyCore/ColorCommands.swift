extension CommandRegistry {
    /// Colors that shapes carry themselves, for command search.
    func registerColors() {
        for (id, title, tooltip) in [
            ("colors.paint", "Paint Colors on Points and Faces", "Color the shape itself, without images or unwrapping. Run again to stop."),
            ("colors.fill", "Fill Shape with the Paint Color", "Gives the selected shapes one color."),
            ("colors.fillFaces", "Fill Selected Faces with the Paint Color", "Gives the faces selected in Edit mode one color.")
        ] {
            register(CommandDescriptor(id: id, title: title, category: "Paint", tooltip: tooltip, scope: .viewport)) { context in
                if context.isReadOnly { return .disabled(reason: "Document is read-only. Save a copy to edit.") }
                return context.hasActivePreview ? .disabled(reason: "Apply or cancel the active preview first.") : .enabled
            }
        }
    }
}
