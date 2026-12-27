import PolyCore
extension CommandRegistry {
    /// Camera actions for command search. The app runs them on the camera in view, or else the selected one.
    func registerCameras() {
        for (id, title, tooltip) in [
            ("camera.fromView", "Add Camera from This View", "Adds a camera that sees what you see now."),
            ("camera.setFocus", "Set Camera Focus", "Click what should be sharp. The rest blurs."),
            ("camera.keyFocus", "Key Camera Focus", "Keeps the focus at this frame, for a focus pull."),
            ("camera.moveWithView", "Move Camera with View", "Orbiting, panning and zooming move the camera."),
            ("camera.guides", "Show or Hide Camera Guides", "Lines that help to compose the picture."),
            ("camera.addBackground", "Add Camera Background…", "A picture or movie to line the shot up with.")
        ] {
            register(CommandDescriptor(id: id, title: title, category: "Camera", tooltip: tooltip, scope: .viewport)) { context in
                if context.isReadOnly { return .disabled(reason: "Document is read-only. Save a copy to edit.") }
                return context.hasActivePreview ? .disabled(reason: "Apply or cancel the active preview first.") : .enabled
            }
        }
        for preset in RealisticPreset.builtIn {
            register(CommandDescriptor(id: "camera.quality.\(preset.name)", title: "Realistic Quality: \(preset.name)", category: "Render",
                                       tooltip: "\(preset.passes) passes and \(preset.bounces) light bounces.", scope: .viewport)) { context in
                if context.isReadOnly { return .disabled(reason: "Document is read-only. Save a copy to edit.") }
                return context.hasActivePreview ? .disabled(reason: "Apply or cancel the active preview first.") : .enabled
            }
        }
    }
}
