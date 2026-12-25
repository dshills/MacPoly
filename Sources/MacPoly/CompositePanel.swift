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
                if let reason = editor.renderEngine.motionBlurRefusal { StudioHint(reason) }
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

/// Renders only a part of a still, which is much quicker for trying things out.
struct RenderRegionControl: View {
    @Environment(\.studioColors) private var colors
    @Bindable var editor: DocumentEditorState

    var body: some View {
        let settings = editor.snapshot.renderSettings
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Only a part of the picture", isOn: Binding(get: { editor.renderRegion != nil }, set: { editor.renderRegion = $0 ? CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5) : nil }))
                .help("Renders the part you choose and leaves the rest empty. Movies always show the whole picture.")
                .accessibilityIdentifier("macpoly.render.regionToggle")
            if let part = editor.renderRegion {
                GeometryReader { room in
                    let size = room.size
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 6).fill(colors.field)
                        Rectangle().fill(colors.accent.opacity(0.28)).overlay(Rectangle().strokeBorder(colors.accent, lineWidth: 1.5))
                            .frame(width: part.width * size.width, height: part.height * size.height)
                            .offset(x: part.minX * size.width, y: part.minY * size.height)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 2).onChanged { drag in
                        let a = CGPoint(x: drag.startLocation.x / size.width, y: drag.startLocation.y / size.height), b = CGPoint(x: drag.location.x / size.width, y: drag.location.y / size.height)
                        editor.renderRegion = CGRect.part(from: a, to: b)
                    })
                }
                .aspectRatio(CGFloat(settings.width) / CGFloat(max(1, settings.height)), contentMode: .fit)
                .frame(maxWidth: 220, maxHeight: 160).frame(maxWidth: .infinity)
                .accessibilityElement().accessibilityLabel("Part of the picture")
                .accessibilityValue(FilmRegion(part: part, width: settings.width, height: settings.height).map { "\($0.width) by \($0.height) pixels" } ?? "All of it")
                .accessibilityIdentifier("macpoly.render.region")
                if let region = FilmRegion(part: part, width: settings.width, height: settings.height) {
                    StudioHint("Drag across the frame to choose. \(region.width) × \(region.height) pixels from \(region.x), \(region.y).")
                }
            }
        }
    }
}
