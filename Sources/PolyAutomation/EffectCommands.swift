import PolyCore
extension CommandRegistry {
    /// Particles, forces and shattering from the command palette. The editor checks what is selected and says what is missing.
    func registerEffects() {
        func add(_ id: String, _ title: String, _ tooltip: String, needsSelection: Bool = true) {
            register(CommandDescriptor(id: "effects.\(id)", title: title, category: "Particles and Forces", tooltip: tooltip, scope: .viewport)) { context in
                if context.isReadOnly { return .disabled(reason: "Document is read-only. Save a copy to edit.") }
                if context.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview first.") }
                if needsSelection, context.selection.selectedObjectIDs.isEmpty { return .disabled(reason: "Select a shape first.") }
                return .enabled
            }
        }
        for starter in ParticleStarter.allCases {
            add("emit.\(starter.rawValue)", "Give Off \(starter.rawValue.capitalized)", "The selected objects give off particles.")
        }
        add("removeParticles", "Remove Particles", "The selected objects no longer give off particles.")
        for kind in ForceField.Kind.allCases {
            add("force.\(kind.rawValue)", "Add \(kind.rawValue.capitalized)", "Adds a force that moves particles, falling objects, cloth and soft bodies.", needsSelection: false)
        }
        add("shatter", "Shatter", "Breaks the selected object into solid pieces.")
    }
}
