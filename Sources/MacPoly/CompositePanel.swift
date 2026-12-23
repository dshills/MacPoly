import PolyCore
import PolyMetal
import SwiftUI

/// The way into compositing from the Render panel.
struct CompositePanel: View {
    let editor: DocumentEditorState
    @Bindable var chrome: StudioChrome

    var body: some View {
        let graph = editor.compositing.graph
        VStack(alignment: .leading, spacing: 9) {
            if let graph {
                let steps = graph.nodes.count { !$0.operation.ports.isEmpty }
                CompositeSwitch(session: editor.compositing).controlSize(.small)
                StudioHint(graph.isActive == true
                           ? "Pictures and movies get their finished look from \(steps) \(steps == 1 ? "step" : "steps")."
                           : "Renders show the plain shot. Turn this on to use the finished look.")
            } else {
                StudioHint("Glow, color, haze and more, added after the render. The render itself stays as it is.")
            }
            Button {
                chrome.showsCompositing.toggle()
            } label: {
                Label(chrome.showsCompositing ? "Back to the Shot" : graph == nil ? "Choose a Look…" : "Edit Compositing…", systemImage: chrome.showsCompositing ? "video" : "camera.filters")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .accessibilityIdentifier("macpoly.render.openCompositorButton")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// How much moving things smear.
struct MotionBlurControl: View {
    @Bindable var editor: DocumentEditorState

    var body: some View {
        let shutter = editor.pathTracerSettings.motionBlurShutter, isRealistic = editor.renderEngine == .pathTracer
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Motion blur", isOn: Binding(get: { shutter > 0 && isRealistic }, set: { editor.pathTracerSettings.motionBlurShutter = $0 ? 0.5 : 0 }))
                .disabled(!isRealistic)
                .help("Moving things smear, as they do in a film camera")
                .accessibilityIdentifier("macpoly.render.motionBlurToggle")
            if !isRealistic {
                StudioHint("Motion blur needs Realistic. Quick shows every frame sharp.")
            } else if shutter > 0 {
                StudioSlider(title: "Shutter", value: shutter, range: 0.1...1, labelWidth: 72, format: { "\(Int(($0 * 100).rounded())) %" }) {
                    editor.pathTracerSettings.motionBlurShutter = min(1, max(0.1, ($0 * 20).rounded() / 20))
                }
                .help("How much of a frame the shutter stays open. 50 % looks like film.")
                .accessibilityIdentifier("macpoly.render.motionBlurSlider")
            }
        }
    }
}
