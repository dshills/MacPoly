import PolyCore
import PolyEvaluation
import SwiftUI

/// Says when a model changed after its textures or light were baked, and bakes again with the settings from then.
struct OldBakeCard: View {
    let editor: DocumentEditorState
    /// Baked light, or textures drawn from detailed models.
    let light: Bool
    /// The selected objects. Without any, the whole project counts.
    let ids: [ObjectID]
    @State private var found = [OldBake]()

    private struct Moment: Equatable { let ids: [ObjectID], revision: UInt64 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(found.prefix(3)) { card($0) }
            if found.count > 3 { StudioHint("and \(found.count - 3) more") }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: Moment(ids: ids, revision: editor.snapshot.revision)) { await look() }
    }

    /// Waits for a pause, because looking evaluates the models.
    private func look() async {
        let snapshot = editor.snapshot, light = light, ids = ids.isEmpty ? nil : ids
        guard snapshot.materials.values.contains(where: { light ? $0.bakedLight?.record != nil : $0.detailBake != nil }) || light && snapshot.hasPointLight else { found = []; return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        let now = await Task.detached(priority: .utility) { OldBake.find(ids, light: light, in: snapshot) }.value
        if !Task.isCancelled { found = now }
    }

    private func card(_ old: OldBake) -> some View {
        let first = old.objectIDs.first.flatMap { editor.snapshot.objects[$0]?.name } ?? ""
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("Out of date", systemImage: "exclamationmark.triangle.fill").fontWeight(.semibold).foregroundStyle(.orange).fixedSize()
                Spacer(minLength: 0)
                Text(old.objectIDs.count == 1 ? first : "\(first) and \(old.objectIDs.count - 1) more").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .font(.system(size: 11.5))
            Text(old.message).font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if let again = old.again {
                    Button("Update", systemImage: "arrow.clockwise") { update(again) }
                        .help("Bakes again with the same settings. One Undo brings the old one back.")
                        .accessibilityIdentifier("macpoly.materials.\(light ? "lightBake" : "textureSet").update")
                }
                Button("Keep") { _ = editor.commit(OldBake.keeping(old, in: editor.snapshot)) }
                    .help(old.isInPoints ? "Leaves the light as it is and stops comparing it with the model" : "Leaves the images as they are and stops comparing them with the model")
                    .accessibilityIdentifier("macpoly.materials.\(light ? "lightBake" : "textureSet").keep")
            }
            .controlSize(.small)
            .disabled(editor.lightBakes.isRunning || editor.textureSets.isRunning)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.materials.\(light ? "lightBake" : "textureSet").outOfDate")
    }

    private func update(_ work: OldBake.Work) {
        switch work {
        case .light(let ids, let settings): editor.lightBakes.bake(ids, settings: settings, in: editor)
        case .points(let ids, let settings): editor.lightBakes.bake(ids, settings: settings, intoPoints: true, in: editor)
        case .detail(let pairs, let settings): editor.textureSets.run(.bake(pairs, settings), in: editor)
        }
    }
}
