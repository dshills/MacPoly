import AppKit
import SwiftUI

/// The switch of both export windows for objects with light in their points.
struct UnlitOption: View {
    @Binding var isOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle("Keep the baked light as it is", isOn: $isOn)
                .help("Gives objects with light in their points an unlit material. Only the file changes, not your project.")
                .accessibilityIdentifier("macpoly.exchange.unlit")
            Text(isOn ? "Lamps in the game engine leave objects with light in their points alone."
                      : "Without this, lamps in the game engine light objects with light in their points twice.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 21) // Below the switch's text.
        }
    }
}

#if DEBUG
extension InterfacePicture {
    /// The GLB sheet of a project with light in its points. A sheet off screen does not answer a press.
    static func unlit(_ isOn: Bool) -> @MainActor (StudioWindowController) throws -> Void {
        { controller in
            let state = controller.macPolyDocument.editorState
            guard let object = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil }), let data = object.kind.meshData,
                  let mesh = state.snapshot.meshes[data.meshID] else { return }
            let lit = try mesh.settingPointLight([SIMD3<Float>](repeating: [0.8, 0.8, 0.8], count: mesh.cornerCount))
            _ = state.commit(.replaceMesh(meshID: data.meshID, newMesh: lit, label: "Light"))
            let sheet = NSWindow()
            sheet.styleMask = [.titled]
            sheet.contentViewController = NSHostingController(rootView: ExchangeSheetContainerView(editorState: state, kind: .exportGLB(currentPose: false), unlit: isOn, dismiss: {}))
            controller.window?.beginSheet(sheet)
        }
    }
}
#endif
