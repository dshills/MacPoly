import AppKit
import PolyCore
import PolyMetal
import SwiftUI

extension DocumentEditorState {
    /// The light on the canvas that pictures may use. None in the plain view, and none for a scene with its own light.
    private var lightOfView: (look: StageLook, dark: Bool)? {
        guard let look = BeautifulView.shared.look, ViewLight.suits(snapshot) else { return nil }
        return (look, NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
    }

    var offersViewLight: Bool { lightOfView != nil }

    /// Which light the next picture uses, if it is the view's.
    var viewLightInUse: String? {
        guard snapshot.renderSettings.viewLight == true, let light = lightOfView else { return nil }
        return light.look.rawValue + (light.dark ? "Night" : "")
    }

    /// What to draw for a picture: the scene, or a copy of it in the light of the view.
    func inViewLight(_ scene: DocumentSnapshot) -> DocumentSnapshot {
        viewLightInUse.flatMap { ViewLight.lit(scene, named: $0) } ?? scene
    }
}

/// Shown only where it changes something. Saved with the project, as one undo step.
struct ViewLightToggle: View {
    @Bindable var editor: DocumentEditorState

    var body: some View {
        if editor.offersViewLight {
            Toggle("Use the light from my view", isOn: Binding(
                get: { editor.snapshot.renderSettings.viewLight == true },
                set: { isOn in
                    var settings = editor.snapshot.renderSettings
                    settings.viewLight = isOn
                    _ = editor.commit(.updateRenderSettings(settings))
                }
            ))
            .toggleStyle(.checkbox)
            .help("Gives the picture the sky and the sun you see while you work. A scene with its own lights or sky keeps them.")
            .accessibilityIdentifier("macpoly.render.viewLight")
        }
    }
}
