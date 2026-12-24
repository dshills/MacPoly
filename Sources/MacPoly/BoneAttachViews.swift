import SwiftUI
import PolyCore
import PolyEvaluation

/// Shown at the top of the canvas while a bone is chosen.
struct BoneAttachHUD: View {
    let editor: DocumentEditorState
    @Environment(\.studioColors) private var colors
    private var tool: BoneAttachTool { editor.boneAttach }

    var body: some View {
        @Bindable var tool = editor.boneAttach
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "link").foregroundStyle(colors.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tool.purpose?.title ?? "").font(.caption.weight(.bold))
                    Text(tool.hoveredName(editor).map { "Click to use “\($0)”" } ?? "Click a bone for \(tool.names(editor))")
                        .font(.caption2).foregroundStyle(.secondary).truncationMode(.middle)
                        .accessibilityIdentifier("macpoly.boneAttach.summary")
                }
                .frame(width: 190, alignment: .leading)
            }
            HStack(spacing: 8) {
                Menu("Choose by Name") {
                    ForEach(tool.choices(editor), id: \.bones.first?.id) { rig in
                        Menu(rig.name) {
                            ForEach(rig.bones) { bone in Button(bone.name) { tool.choose(bone, editor: editor) } }
                        }
                    }
                }
                .fixedSize()
                .help("Pick the bone from a list instead of the canvas")
                .accessibilityIdentifier("macpoly.boneAttach.list")
                Button("Cancel") { tool.cancel(editor: editor) }
                    .help("Leave everything as it is (Escape)")
                    .accessibilityIdentifier("macpoly.boneAttach.cancel")
            }
            Toggle("Move it onto the bone", isOn: Binding(get: { tool.place == .bone }, set: { tool.place = $0 ? .bone : .keep }))
                .toggleStyle(.checkbox)
                .help("Off keeps the object exactly where it is")
                .accessibilityIdentifier("macpoly.boneAttach.place")
        }
        .controlSize(.small)
        .font(.caption)
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .fixedSize()
        .studioGlassPanel(cornerRadius: 11)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tool.purpose?.title ?? "Attach to Bone")
        .accessibilityIdentifier("macpoly.viewport.boneAttachHUD")
    }
}

/// The name of the bone that a click would take, right beside it.
struct BoneNameTag: View {
    let name: String
    @Environment(\.studioColors) private var colors

    var body: some View {
        Text(name)
            .font(.system(size: 12, weight: .semibold)).lineLimit(1)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .studioGlassPanel(cornerRadius: 8)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(colors.accent, lineWidth: 1.5))
            .fixedSize()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// On the canvas while an object on a bone is selected: which bone, and what can happen at this frame.
struct HeldObjectCard: View {
    let editor: DocumentEditorState
    let object: SceneObject
    let constraint: ObjectConstraint
    let attachment: BoneAttachment
    @Environment(\.studioColors) private var colors

    var body: some View {
        let bone = editor.snapshot.boneName(attachment.bone), holds = editor.boneAttach.holder(of: object.id, editor) == attachment.bone
        HStack(spacing: 8) {
            Image(systemName: "link").foregroundStyle(holds ? colors.accent : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(object.name).font(.caption.weight(.bold))
                Text(holds ? "Held by “\(bone)”" : "Not held at frame \(editor.currentFrame)").font(.caption2).foregroundStyle(.secondary)
                    .accessibilityIdentifier("macpoly.boneAttach.status")
            }
            .truncationMode(.middle)
            .frame(maxWidth: 170, alignment: .leading)
            BoneAttachmentButtons(editor: editor, owner: object.id, constraint: constraint.id, bone: attachment.bone, holds: holds)
        }
        .controlSize(.small)
        .font(.caption)
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .fixedSize()
        .studioGlassPanel(cornerRadius: 11)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Attached Object")
        .accessibilityIdentifier("macpoly.viewport.heldObject")
    }
}

/// The same choices on the canvas and in the inspector.
struct BoneAttachmentButtons: View {
    let editor: DocumentEditorState
    let owner: ObjectID
    let constraint: UUID
    let bone: BoneLink
    let holds: Bool

    var body: some View {
        if holds {
            Button("Let Go Here") { editor.boneAttach.letGo([owner], editor: editor) }
                .help("From frame \(editor.currentFrame) on it stays where it is now")
                .accessibilityIdentifier("macpoly.boneAttach.letGo")
        } else {
            Button("Pick Up Here") { editor.boneAttach.pickUp([owner], bone.skeletonID, bone.jointID, editor: editor) }
                .help("From frame \(editor.currentFrame) on, “\(editor.snapshot.boneName(bone))” holds it")
                .accessibilityIdentifier("macpoly.boneAttach.pickUp")
        }
        Button("Detach") { editor.boneAttach.detach([owner], only: [constraint], editor: editor) }
            .help("Take it off this bone for good. It stays where it is.")
            .accessibilityIdentifier("macpoly.boneAttach.detach")
    }
}

/// What the inspector shows for an object on a bone.
struct BoneAttachmentControls: View {
    let editor: DocumentEditorState
    let owner: SceneObject
    let constraint: ObjectConstraint
    let attachment: BoneAttachment

    private var character: String {
        attachment.bone.characterID.flatMap { editor.snapshot.objects[$0]?.name } ?? editor.snapshot.skeletons[attachment.bone.skeletonID]?.name ?? "Missing Character"
    }
    private var holdsNow: Bool { editor.boneAttach.holder(of: owner.id, editor) == attachment.bone }

    var body: some View {
        LabeledContent("Bone", value: "\(editor.snapshot.boneName(attachment.bone)) of \(character)")
            .font(.caption).lineLimit(1).truncationMode(.middle)
            .accessibilityIdentifier("macpoly.inspector.attachedBone")
        if holdsNow, let parent = owner.parentID.flatMap({ editor.snapshot.objects[$0]?.name }) {
            StudioHint("“\(parent)” does not move it while the bone holds it.")
        }
        HStack(spacing: 6) {
            BoneAttachmentButtons(editor: editor, owner: owner.id, constraint: constraint.id, bone: attachment.bone, holds: holdsNow)
        }
        .controlSize(.small)
    }
}
