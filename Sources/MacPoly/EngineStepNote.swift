import AppKit
import PolyCore
import SwiftUI

/// What is left to do in the game engine after an export, so that nobody wonders where the shine went.
struct EngineStepNote: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "photo.on.rectangle.angled").foregroundStyle(.tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("One step in the engine").font(.system(size: 13, weight: .semibold))
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("macpoly.exchange.engineStep")
    }
}

#if DEBUG
extension InterfacePicture {
    /// The export window for an FBX file of a crate with a baked picture of roughness, metal and occlusion.
    static func fbxPictures(_ controller: StudioWindowController) throws {
        let state = controller.macPolyDocument.editorState
        var scene = state.committedSnapshot
        guard let id = scene.objects.values.first(where: { $0.kind.meshData != nil })?.id, case .mesh(var data)? = scene.objects[id]?.kind else { throw CheckFailure(description: "No object") }
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([200, 180, 0, 255]), width: 1, height: 1, isSRGB: false, preserveAlpha: false).get()
        let image = PolyCore.ImageResource(name: "Crate Surface", format: .png, width: 1, height: 1, encodedBytes: png)
        var wood = MaterialResource(name: "Crate Wood", metallicFactor: 1, roughnessFactor: 1)
        wood.metallicRoughnessTexture = TextureBinding(imageID: image.id)
        wood.occlusionTexture = wood.metallicRoughnessTexture
        data.materialSlots = [wood.id]
        scene.objects[id]?.kind = .mesh(data)
        scene.materials[wood.id] = wood
        scene.images[image.id] = image
        let sheet = NSWindow()
        sheet.styleMask = [.titled]
        sheet.contentViewController = NSHostingController(rootView: ExchangeStudioView(snapshot: scene, selection: state.selection, frame: 0, writes: .fbx, close: {}))
        controller.window?.beginSheet(sheet)
    }
}
#endif
