import PolyCore
import SwiftUI

/// Shows its content while the bump picture of a material has its slopes the other way round.
private struct WhenReliefIsInsideOut<Content: View>: View {
    let material: MaterialResource
    let editor: DocumentEditorState
    @ViewBuilder let content: Content
    @State private var isInsideOut = false

    private struct Moment: Hashable { let material: MaterialID, picture: String? }

    private var picture: PolyCore.ImageResource? { material.normalTexture.flatMap { editor.snapshot.images[$0.imageID] } }

    var body: some View {
        Group {
            if isInsideOut { content } else { Color.clear.frame(width: 0, height: 0).accessibilityHidden(true) }
        }
        .task(id: Moment(material: material.id, picture: picture?.sha256)) {
            isInsideOut = false
            let snapshot = editor.snapshot, material = material
            guard snapshot.hasOwnRelief(material) else { return }
            let found = await Task.detached(priority: .utility) { snapshot.reliefInsideOut(material) }.value
            if !Task.isCancelled { isInsideOut = found }
        }
    }
}

/// Tells when a bump picture shows its slopes the other way round, and turns it with one click.
struct ReliefHint: View {
    let material: MaterialResource
    let editor: DocumentEditorState

    var body: some View {
        WhenReliefIsInsideOut(material: material, editor: editor) {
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
        }
    }

    private func turn() {
        do { _ = editor.commit(try editor.snapshot.turningRelief(of: material.id)) } catch { editor.statusBannerMessage = error.localizedDescription }
    }
}

/// A sign on the title of the closed Images section, where the hint itself is out of sight. A click opens the section.
struct ReliefSign: View {
    let material: MaterialResource
    let editor: DocumentEditorState
    @AppStorage("macpoly.section.open.Images", store: StudioSectionStore.defaults) private var isOpen = false

    var body: some View {
        if !isOpen {
            WhenReliefIsInsideOut(material: material, editor: editor) {
                Button { isOpen = true } label: {
                    let sign = Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.orange)
                    // In a very narrow panel the triangle stays, and the words go.
                    ViewThatFits(in: .horizontal) {
                        ForEach(["Bumps look inside out", "Bumps inside out"], id: \.self) { words in
                            HStack(spacing: 5) {
                                sign
                                Text(words).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                            }
                        }
                        sign.frame(width: 24)
                    }
                    .frame(height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("The bumps of this material look inside out. Click to see more.")
                .accessibilityLabel("The bumps look inside out. Open Images.")
                .accessibilityIdentifier("macpoly.materials.reliefSign")
            }
        }
    }
}
