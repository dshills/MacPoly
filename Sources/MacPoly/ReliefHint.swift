import PolyCore
import SwiftUI

/// Tells when a bump picture shows its slopes the other way round, and turns it with one click.
struct ReliefHint: View {
    let material: MaterialResource
    let editor: DocumentEditorState
    @State private var isInsideOut = false

    private struct Moment: Hashable { let material: MaterialID, picture: String? }

    private var picture: PolyCore.ImageResource? { material.normalTexture.flatMap { editor.snapshot.images[$0.imageID] } }

    var body: some View {
        Group {
            if isInsideOut {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                    StudioHint("These bumps look inside out.")
                    Spacer(minLength: 4)
                    Button("Turn Around") { turn() }
                        .controlSize(.small)
                        .help("Turns the picture so that bumps stand out again")
                        .accessibilityIdentifier("macpoly.materials.turnRelief")
                }
                .padding(8)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityElement(children: .contain)
            } else {
                Color.clear.frame(height: 0).accessibilityHidden(true)
            }
        }
        .task(id: Moment(material: material.id, picture: picture?.sha256)) {
            isInsideOut = false
            let snapshot = editor.snapshot, material = material
            guard snapshot.hasOwnRelief(material) else { return }
            let found = await Task.detached(priority: .utility) { snapshot.reliefInsideOut(material) }.value
            if !Task.isCancelled { isInsideOut = found }
        }
    }

    private func turn() {
        do { _ = editor.commit(try editor.snapshot.turningRelief(of: material.id)) } catch { editor.statusBannerMessage = error.localizedDescription }
    }
}
