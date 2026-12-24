import SwiftUI
import PolyCore

extension DocumentEditorState {
    func requestObjectDeletion(_ ids: [ObjectID]) {
        guard !ids.isEmpty, !hasActivePreview, !snapshot.isReadOnly, selection.mode == .object else {
            reportTransientError("Finish the current edit and select objects in an editable scene.")
            return
        }
        let review = ObjectDeletion(scene: snapshot, stamp: history.request, ids: ids, releasing: releasing)
        guard ids.allSatisfy({ snapshot.objects[$0] != nil }) else {
            reportTransientError("The selection changed. Select the objects again.")
            return
        }
        if review.needsReview {
            deletionReview = review
        } else if let reason = review.blocker(in: snapshot, includeDescendants: false) {
            // Something in a character's hands may be unable to stay on its own. Then the person decides.
            if review.descendants.isEmpty { reportTransientError(reason) } else { deletionReview = review }
        } else {
            _ = commit(review.characters.command(deleting: review.targets, keepChildren: true, in: snapshot))
        }
    }

    func confirmDeletion(_ review: ObjectDeletion, includeDescendants: Bool) -> Bool {
        guard deletionReview?.id == review.id, review.stamp == history.request, !hasActivePreview,
              review.blocker(in: snapshot, includeDescendants: includeDescendants) == nil else { return false }
        return commit(review.characters.command(deleting: review.targets, keepChildren: !includeDescendants, in: snapshot))
    }
}

struct ObjectDeletionSheet: View {
    @Bindable var editor: DocumentEditorState
    let review: ObjectDeletion
    @State private var includeDescendants = false
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let ids = review.affected(includeDescendants: includeDescendants)
        let hidden = review.hidden.intersection(ids).count
        let tracked = review.tracked.intersection(ids).count
        let issue = review.blocker(in: editor.snapshot, includeDescendants: includeDescendants)
        VStack(alignment: .leading, spacing: 12) {
            Label("Review Deletion", systemImage: "trash").font(.title2.weight(.semibold))
            if !review.descendants.isEmpty {
                Toggle("Also delete descendants (\(review.descendants.count))", isOn: $includeDescendants)
                    .accessibilityIdentifier("macpoly.delete.descendants")
                if !includeDescendants {
                    Text("Surviving children will keep their world transforms.").foregroundStyle(.secondary)
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(ids, id: \.self) { id in
                        HStack {
                            Text(verbatim: editor.snapshot.objects[id]?.name ?? "Missing object").lineLimit(1)
                            Spacer()
                            if review.hidden.contains(id) { Image(systemName: "eye.slash").accessibilityLabel("Hidden") }
                            if review.tracked.contains(id) { Image(systemName: "timeline.selection").accessibilityLabel("Animated") }
                            if review.camera == id { Text("Shot camera") }
                        }
                        Divider()
                    }
                }.padding(8)
            }
            .frame(height: min(180, CGFloat(ids.count) * 32 + 20))
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            if hidden > 0 { Text("Hidden in the viewport (\(hidden))").foregroundStyle(.orange) }
            ForEach(review.consequences(includeDescendants: includeDescendants), id: \.self) { Text($0).fixedSize(horizontal: false, vertical: true) }
            if tracked > 0 { Text("The animation of \(tracked) of these objects goes too.") }
            if let issue { Text(issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            if failed { Text("Couldn’t delete these objects. Cancel and review the selection.").foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Delete (\(ids.count))", role: .destructive) {
                    if editor.confirmDeletion(review, includeDescendants: includeDescendants) { dismiss() }
                    else { failed = true }
                }
                .disabled(issue != nil || editor.hasActivePreview || review.stamp != editor.history.request)
                .accessibilityIdentifier("macpoly.delete.confirm")
            }
        }
        .padding(20).frame(width: 420)
    }
}
