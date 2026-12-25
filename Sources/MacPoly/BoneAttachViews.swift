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
                    Text(tool.title(editor)).font(.caption.weight(.bold))
                    Text(tool.hoveredName(editor).map { "Click to use “\($0)”" } ?? (tool.choosesTarget ? "Click what \(tool.names(editor)) should follow" : "Click a bone for \(tool.names(editor))"))
                        .font(.caption2).foregroundStyle(.secondary).truncationMode(.middle)
                        .accessibilityIdentifier("macpoly.boneAttach.summary")
                }
                .frame(width: 190, alignment: .leading)
            }
            HStack(spacing: 8) {
                Menu {
                    if tool.choosesTarget {
                        ForEach(tool.others(editor)) { object in Button(object.name) { tool.choose(object.id, editor: editor) } }
                        if tool.canStandOnNothing {
                            Divider()
                            Button("Level Floor, Without an Object") { tool.standOnNothing(editor: editor) }
                        }
                        Divider()
                    }
                    ForEach(tool.takesBones(editor) ? tool.choices(editor) : [], id: \.bones.first?.id) { rig in
                        Menu(tool.choosesTarget ? "Bones of \(rig.name)" : rig.name) {
                            ForEach(rig.bones) { bone in
                                let shown = tool.name(of: bone.jointID, in: bone.skeletonID, editor)
                                Button(shown == bone.name ? shown : "\(shown) (\(bone.name))") { tool.choose(bone, editor: editor) }
                                    .help(bone.name)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text("Choose by Name")
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).accessibilityHidden(true)
                    }
                }
                .menuStyle(.button).buttonStyle(.studioQuiet)
                .fixedSize()
                .help("Pick from a list instead of the canvas")
                .accessibilityIdentifier("macpoly.boneAttach.list")
                Button("Cancel") { tool.cancel(editor: editor) }
                    .buttonStyle(.studioQuiet)
                    .help("Leave everything as it is (Escape)")
                    .accessibilityIdentifier("macpoly.boneAttach.cancel")
            }
            if !tool.choosesTarget {
                Picker("Place", selection: Binding(get: { tool.place }, set: { tool.place = $0 })) {
                    Text("Where It Is").tag(BoneAttachmentMotion.Place.keep)
                    Text("In the Hand").tag(BoneAttachmentMotion.Place.hand)
                    Text("On the Bone").tag(BoneAttachmentMotion.Place.bone)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                    .help("In the Hand lays the handle into the closed hand, with the blade up. The origin of the object should be the middle of its handle.")
                    .accessibilityIdentifier("macpoly.boneAttach.place")
            }
        }
        .controlSize(.small)
        .font(.caption)
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .fixedSize()
        .studioGlassPanel(cornerRadius: 11)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tool.title(editor))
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
        let bone = editor.boneAttach.name(of: attachment.bone, editor), holds = editor.boneAttach.holder(of: object.id, editor) == attachment.bone
        // The buttons stand below, so that a small window keeps its view controls.
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "link").foregroundStyle(holds ? colors.accent : Color.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(object.name).font(.caption.weight(.bold))
                    Text(holds ? "Held by “\(bone)”" : "Not held at frame \(editor.currentFrame)").font(.caption2).foregroundStyle(.secondary)
                        .help("The bone is called “\(editor.snapshot.boneName(attachment.bone))”")
                        .accessibilityIdentifier("macpoly.boneAttach.status")
                }
                .truncationMode(.middle)
                .frame(maxWidth: 170, alignment: .leading)
            }
            HStack(spacing: 8) {
                BoneAttachmentButtons(editor: editor, owner: object.id, constraint: constraint.id, bone: attachment.bone, holds: holds, onCanvas: true)
            }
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

/// The same choices on the canvas and in the inspector. Each cue names its frame. A still scene has no frames to choose from.
struct BoneAttachmentButtons: View {
    let editor: DocumentEditorState
    let owner: ObjectID
    let constraint: UUID
    let bone: BoneLink
    let holds: Bool
    var onCanvas = false

    var body: some View {
        if editor.boneAttach.hasMoments(editor) {
            if onCanvas { cue.buttonStyle(.studioPrimary) } else { cue }
        }
        if onCanvas { detach.buttonStyle(.studioQuiet) } else { detach }
    }

    @ViewBuilder private var cue: some View {
        let frame = editor.currentFrame, name = editor.boneAttach.name(of: bone, editor)
        if holds {
            Button("Let Go at Frame \(frame)") { editor.boneAttach.letGo([owner], editor: editor) }
                .help("“\(name)” holds it until frame \(frame), and from there on it stays where it was let go")
                .accessibilityIdentifier("macpoly.boneAttach.letGo")
        } else {
            Button("Pick Up at Frame \(frame)") { editor.boneAttach.pickUp([owner], bone.skeletonID, bone.jointID, editor: editor) }
                .help("“\(name)” holds it from frame \(frame) on")
                .accessibilityIdentifier("macpoly.boneAttach.pickUp")
        }
    }

    private var detach: some View {
        Button("Detach") { editor.boneAttach.detach([owner], only: [constraint], editor: editor) }
            .help(editor.boneAttach.hasMoments(editor) ? "Takes it off the bone for the whole animation" : "Takes it off the bone and leaves it where it is")
            .accessibilityIdentifier("macpoly.boneAttach.detach")
    }
}

/// "Held by Left Hand of Body", in place of the name of the rule.
struct HeldByLabel: View {
    let editor: DocumentEditorState
    let owner: SceneObject
    let attachment: BoneAttachment

    var body: some View {
        let link = attachment.bone, holds = editor.boneAttach.holder(of: owner.id, editor) == link
        let character = link.characterID.flatMap { editor.snapshot.objects[$0]?.name } ?? editor.snapshot.skeletons[link.skeletonID]?.name ?? "Missing Character"
        let place = "\(editor.boneAttach.name(of: link, editor)) of \(character)"
        Text(holds ? "Held by \(place)" : "\(place), not at frame \(editor.currentFrame)")
            .font(.caption.weight(.semibold)).lineLimit(1).truncationMode(.middle)
            .help("Bone “\(editor.snapshot.boneName(link))” of “\(character)”")
            .accessibilityIdentifier("macpoly.inspector.attachedBone")
    }
}

/// What the inspector offers for an object on a bone.
struct BoneAttachmentControls: View {
    let editor: DocumentEditorState
    let owner: SceneObject
    let constraint: ObjectConstraint
    let attachment: BoneAttachment

    var body: some View {
        let holds = editor.boneAttach.holder(of: owner.id, editor) == attachment.bone
        if holds, let parent = owner.parentID.flatMap({ editor.snapshot.objects[$0]?.name }) {
            StudioHint("“\(parent)” does not move it while the bone holds it.")
        }
        HStack(spacing: 6) {
            BoneAttachmentButtons(editor: editor, owner: owner.id, constraint: constraint.id, bone: attachment.bone, holds: holds)
        }
        .controlSize(.small)
    }
}

/// Chooses what a rule follows: an object, or one bone of a character. By a click in the canvas, or from a list.
struct ConstraintTargetMenu: View {
    let editor: DocumentEditorState
    let owner: ObjectID
    let constraint: ObjectConstraint
    let choices: [SceneObject]
    var title = "Target"
    var nothing = "None"

    private var current: String {
        if let bone = constraint.targetBone {
            let character = bone.characterID.flatMap { editor.snapshot.objects[$0]?.name } ?? editor.snapshot.skeletons[bone.skeletonID]?.name
            return editor.boneAttach.name(of: bone, editor) + (character.map { " of \($0)" } ?? "")
        }
        return constraint.kind.dependency.map { editor.snapshot.objects[$0]?.name ?? "Deleted Object" } ?? nothing
    }

    private func set(_ id: ObjectID?) {
        do {
            let next = try FootTilt.keepingHeight(constraint.following(id), after: constraint, owner, in: editor.snapshot, at: BoneAttachTool.moment(editor))
            _ = editor.commit(.updateConstraint(objectID: owner, constraint: next))
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    private func set(_ bone: BoneAttachTool.Choice) {
        let link = BoneLink(skeletonID: bone.skeletonID, jointID: bone.jointID, characterID: editor.snapshot.character(of: bone.skeletonID))
        _ = editor.commit(.updateConstraint(objectID: owner, constraint: constraint.following(link)))
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            Spacer(minLength: 4)
            Menu {
                Button(nothing) { set(nil) }
                ForEach(choices, id: \.id) { object in Button(object.name) { set(object.id) } }
                let rigs = editor.boneAttach.choices(editor)
                if !rigs.isEmpty, constraint.kind.canTargetBone {
                    Divider()
                    ForEach(rigs, id: \.bones.first?.id) { rig in
                        Menu("Bones of \(rig.name)") {
                            ForEach(rig.bones) { bone in Button(editor.boneAttach.name(of: bone.jointID, in: bone.skeletonID, editor)) { set(bone) }.help(bone.name) }
                        }
                    }
                }
            } label: { Text(current).lineLimit(1).truncationMode(.middle) }
            .accessibilityLabel("Target of \(constraint.name)")
            .accessibilityValue(current)
            .accessibilityIdentifier("macpoly.inspector.constraintTarget")
            .fixedSize(horizontal: false, vertical: true)
            .help(constraint.kind.canTargetBone ? "An object, or one bone of a character" : "An object")
            Button { editor.boneAttach.chooseTarget(of: constraint.id, on: owner, editor: editor) } label: { Image(systemName: "scope") }
                .help(constraint.kind.canTargetBone ? "Click in Canvas: choose the object or bone right there" : "Click in Canvas: choose the object right there")
                .accessibilityLabel("Click in canvas to choose the target of \(constraint.name)")
                .accessibilityIdentifier("macpoly.inspector.constraintTargetClick")
        }
        .font(.caption)
        .controlSize(.mini)
    }
}
