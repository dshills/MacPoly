import SwiftUI
import PolyCore

/// Both Delete and the tree's row menu use the same review. Capture the
/// history token so a later edit or selection change invalidates the sheet.
struct ObjectDeletion: Identifiable {
    let id = UUID()
    let stamp: HistoryRequest
    let targets: [ObjectID]
    let descendants: [ObjectID]
    let hidden: Set<ObjectID>
    let tracked: Set<ObjectID>
    let camera: ObjectID?

    init(scene: DocumentSnapshot, stamp: HistoryRequest, ids: [ObjectID]) {
        self.stamp = stamp
        let requested = Set(ids)
        targets = scene.objectOrder.filter(requested.contains)
        let included = scene.objectSubtrees(rootedAt: requested)
        descendants = scene.objectOrder.filter { included.contains($0) && !requested.contains($0) }
        hidden = Set(included.filter { !scene.effectiveViewportVisible(objectID: $0) })
        tracked = Set(scene.clips.values.flatMap { $0.tracks.map(\.target.objectID) }).intersection(included)
        camera = scene.renderSettings.activeCameraID.flatMap { included.contains($0) ? $0 : nil }
    }

    var needsReview: Bool {
        targets.count > 1 || !descendants.isEmpty || !hidden.isEmpty || !tracked.isEmpty || camera != nil
    }

    func affected(includeDescendants: Bool) -> [ObjectID] {
        includeDescendants ? targets + descendants : targets
    }

    func blocker(in scene: DocumentSnapshot, includeDescendants: Bool) -> String? {
        let removing = Set(affected(includeDescendants: includeDescendants))
        for id in removing {
            guard let object = scene.objects[id], scene.belongsToSelectedScene(id) else {
                return "Deletion would affect an object outside the active scene."
            }
            if scene.effectiveLocked(objectID: id) { return "Unlock “\(object.name)” before deleting it." }
        }
        if !includeDescendants {
            for id in descendants {
                guard let obj = scene.objects[id], let parent = obj.parentID, removing.contains(parent) else { continue }
                if !scene.belongsToSelectedScene(id) || scene.effectiveLocked(objectID: id) || scene.hasTransformAnimationTracks(for: id) {
                    return "“\(obj.name)” cannot be reparented. Check its scene, lock and animation."
                }
            }
        }
        return nil
    }
}

extension DocumentEditorState {
    func requestObjectDeletion(_ ids: [ObjectID]) {
        guard !ids.isEmpty, !hasActivePreview, !snapshot.isReadOnly, selection.mode == .object else {
            reportTransientError("Finish the current edit and select objects in an editable scene.")
            return
        }
        let review = ObjectDeletion(scene: snapshot, stamp: history.request, ids: ids)
        guard review.targets.count == Set(ids).count else {
            reportTransientError("The selection changed. Select the objects again.")
            return
        }
        if review.needsReview {
            deletionReview = review
        } else if let reason = review.blocker(in: snapshot, includeDescendants: false) {
            reportTransientError(reason)
        } else {
            _ = commit(.deleteObjects(objectIDs: review.targets, keepChildren: true))
        }
    }

    func confirmDeletion(_ review: ObjectDeletion, includeDescendants: Bool) -> Bool {
        guard deletionReview?.id == review.id, review.stamp == history.request, !hasActivePreview,
              review.blocker(in: snapshot, includeDescendants: includeDescendants) == nil else { return false }
        return commit(.deleteObjects(objectIDs: review.targets, keepChildren: !includeDescendants))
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
            if tracked > 0 { Text("Animation tracks for \(tracked) of these objects will also be removed.") }
            if let issue { Text(issue).foregroundStyle(.red) }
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
