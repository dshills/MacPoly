import PolyCore
import SwiftUI

/// A pose from the Library that needs a key to show, because the character is animated.
struct PoseKeyOffer {
    let title: String
    let pose: RigPose
    let names: [JointID: String]
    let skeleton: SkeletonID
    /// Where it was dropped on the canvas. Nil when it was clicked in the Library.
    let place: CGPoint?
    /// The offer is about the scene as it was, so it goes away with the next edit.
    let revision: UInt64

    static let size = CGSize(width: 290, height: 128)

    /// Beside the drop and inside the canvas.
    func center(in area: CGSize) -> CGPoint {
        let half = CGSize(width: Self.size.width / 2 + 12, height: Self.size.height / 2 + 12)
        let wanted = place.map { CGPoint(x: $0.x, y: $0.y + half.height + 8) } ?? CGPoint(x: area.width / 2, y: area.height - half.height)
        return CGPoint(x: min(max(wanted.x, half.width), max(area.width - half.width, half.width)),
                       y: min(max(wanted.y, half.height), max(area.height - half.height, half.height)))
    }
}

extension RigTool {
    /// Offers a key for a pose that would not show without one. False when a key would not help either.
    func offerKey(for title: String, _ pose: RigPose, names: [JointID: String], on id: SkeletonID, at place: CGPoint?, editor: DocumentEditorState) -> Bool {
        guard !editor.autoKeyEnabled, canKey(pose, names: names, on: id, editor: editor) else { return false }
        keyOffer = PoseKeyOffer(title: title, pose: pose, names: names, skeleton: id, place: place, revision: editor.snapshot.revision)
        return true
    }

    func acceptKeyOffer(editor: DocumentEditorState) {
        guard let offer = keyOffer else { return }
        keyOffer = nil
        do {
            guard try use(offer.pose, names: offer.names, on: offer.skeleton, keyed: true, editor: editor) else { return }
            editor.statusBannerMessage = "“\(offer.title)” is keyed at frame \(editor.currentFrame)."
        } catch { editor.reportTransientError(error.localizedDescription) }
    }
}

/// Stands where the pose was dropped.
struct PoseKeyCard: View {
    let editor: DocumentEditorState
    let area: CGSize

    var body: some View {
        if let offer = editor.rig.keyOffer, offer.revision == editor.snapshot.revision {
            VStack(alignment: .leading, spacing: 8) {
                Text("This character is animated").font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text("Its keys would hide “\(offer.title)”. A key at frame \(editor.currentFrame) makes the pose part of the animation.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                HStack {
                    Spacer()
                    Button("Cancel") { editor.rig.keyOffer = nil }.keyboardShortcut(.cancelAction).accessibilityIdentifier("macpoly.pose.offer.cancel")
                    Button("Set a Key") { editor.rig.acceptKeyOffer(editor: editor) }.buttonStyle(.studioPrimary)
                        .accessibilityIdentifier("macpoly.pose.offer.key")
                }
                .controlSize(.small)
            }
            .padding(12)
            .frame(width: PoseKeyOffer.size.width, height: PoseKeyOffer.size.height)
            .studioGlassPanel(cornerRadius: 11)
            .position(offer.center(in: area))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Pose needs a key")
            .accessibilityIdentifier("macpoly.pose.offer")
        }
    }
}
