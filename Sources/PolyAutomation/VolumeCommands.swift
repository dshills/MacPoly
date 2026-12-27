extension CommandRegistry {
    /// Smoke, fire and fog.
    func registerVolumes() {
        func add(_ id: String, _ title: String, _ tooltip: String, needsSelection: Bool = false) {
            register(CommandDescriptor(id: "volume.\(id)", title: title, category: "Smoke and Fire", tooltip: tooltip, scope: .viewport)) { context in
                if context.isReadOnly { return .disabled(reason: "Document is read-only. Save a copy to edit.") }
                if context.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview first.") }
                if needsSelection, context.selection.selectedObjectIDs.isEmpty { return .disabled(reason: "Select smoke or fire first.") }
                return .enabled
            }
        }
        add("smoke", "Add Smoke", "Smoke rises from the selected shape, or from a small source of its own.")
        add("fire", "Add Fire", "The selected shape burns, or a small source of its own.")
        add("fog", "Add Fog", "Fog fills the scene.")
        add("bake", "Bake Smoke or Fire", "Works out every frame of the selected smoke or fire and plays it.", needsSelection: true)
        add("fromMesh", "Mesh to Fog", "Turns the selected meshes into fog of the same shape.", needsSelection: true)
        add("mesh", "Smoke or Fire to Mesh", "Turns the smoke or fire at this frame into a shape to model, print or export.", needsSelection: true)
        add("clear", "Clear Smoke or Fire Bake", "Takes the baked frames of the selected smoke or fire out of the project.", needsSelection: true)
    }
}
