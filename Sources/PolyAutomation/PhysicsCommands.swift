import PolyCore
extension CommandRegistry {
    /// Physics from the command palette. The editor checks what is selected and says what is missing.
    func registerPhysics() {
        func add(_ id: String, _ title: String, _ tooltip: String, scope: CommandScope = .viewport, needsSelection: Bool = true) {
            register(CommandDescriptor(id: "physics.\(id)", title: title, category: "Physics", tooltip: tooltip, scope: scope)) { context in
                if context.isReadOnly { return .disabled(reason: "Document is read-only. Save a copy to edit.") }
                if context.hasActivePreview { return .disabled(reason: "Apply or cancel the active preview first.") }
                if needsSelection, context.selection.selectedObjectIDs.isEmpty { return .disabled(reason: "Select a shape first.") }
                if scope == .editMode, context.mode != .edit || context.selection.totalComponentCount == 0 {
                    return .disabled(reason: "Select points in Edit mode first.")
                }
                return .enabled
            }
        }
        add("rigid", "Make It Fall", "The selected objects drop, tumble and bump into things.")
        add("obstacle", "Make It an Obstacle", "The selected objects stay put and others hit them.")
        add("cloth", "Make It Cloth", "The selected objects fold and drape like fabric.")
        add("soft", "Make It Soft", "The selected objects squash and spring back.")
        add("remove", "Remove Physics", "Takes the selected objects out of physics.")
        for (kind, title) in [(PhysicsJoint.Kind.fixed, "Join: Fixed"), (.hinge, "Join: Hinge"), (.ball, "Join: Ball"),
                              (.slider, "Join: Slider"), (.spring, "Join: Spring"), (.distance, "Join: Distance")] {
            add("join.\(kind.rawValue)", title, "Joins the two selected objects, or one object to the world.")
        }
        add("pin", "Pin Selected Points", "The selected points of cloth and soft bodies hold still.", scope: .editMode)
        add("unpin", "Unpin Selected Points", "The selected points of cloth and soft bodies move freely again.", scope: .editMode)
        add("simulate", "Simulate Physics", "Works out the motion and plays it.", needsSelection: false)
        add("removeResult", "Remove Physics Result", "Takes out the solved motion and brings the authored animation back.", needsSelection: false)
    }
}
