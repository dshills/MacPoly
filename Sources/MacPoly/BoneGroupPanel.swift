import PolyCore
import PolyMetal
import SwiftUI

extension BoneGroupColor {
    var swiftUI: Color { Color(.sRGB, red: Double(shade.x), green: Double(shade.y), blue: Double(shade.z)) }
}

/// The groups of the armature that is being posed: color, name, bones and whether they show.
struct BoneGroupPanel: View {
    @Bindable var editor: DocumentEditorState
    @State private var renaming: UUID?
    @State private var draft = ""
    @FocusState private var isTyping: Bool

    private var tool: RigTool { editor.rig }

    var body: some View {
        if let rig = tool.rig(editor) {
            let groups = rig.rigAuthoring?.collections ?? [], chosen = tool.bones, hidden = rig.hiddenGroupCount
            if hidden > 0 {
                HStack {
                    Label(hidden == 1 ? "1 group hidden" : "\(hidden) groups hidden", systemImage: "eye.slash.fill")
                    Spacer()
                    Button("Show All") { tool.changeGroups("Show All Bones", editor: editor) { $0.showAllBones() } }
                        .help("Show the bones of all groups").accessibilityIdentifier("macpoly.rig.groups.showAll")
                }
            }
            HStack {
                StudioCaption("Bone Groups")
                Spacer()
                Button("New Group") { tool.changeGroups("New Bone Group", editor: editor) { try $0.addBoneGroup(joints: chosen) } }
                    .disabled(chosen.isEmpty)
                    .help(chosen.isEmpty ? "Select some bones first" : "Make a group of the selected bones").accessibilityIdentifier("macpoly.rig.groups.new")
            }
            if groups.isEmpty { StudioHint("Groups give bones a color and hide the ones you do not need. MacPoly can make them for body, arms and legs.") }
            ScrollView {
                VStack(spacing: 2) { ForEach(groups) { row($0, chosen) } }
            }
            .frame(height: min(300, CGFloat(groups.count) * 30))
            let isPlain = groups.allSatisfy { ReadyBoneGroup(rawValue: $0.name) == nil }, isGray = !groups.isEmpty && groups.allSatisfy { $0.color == nil }
            if isPlain || isGray {
                HStack {
                    if isPlain {
                        Button("Make Groups") { tool.changeGroups("Make Bone Groups", editor: editor) { try $0.addReadyGroups() } }
                            .help("Add groups for body, arms, legs and more. Your own groups stay as they are").accessibilityIdentifier("macpoly.rig.groups.make")
                    }
                    if isGray {
                        Button("Add Colors") { tool.changeGroups("Color Bone Groups", editor: editor) { try $0.addGroupColors() } }
                            .help("Give the groups their colors").accessibilityIdentifier("macpoly.rig.groups.colors")
                    }
                }
            }
        }
    }

    private func row(_ group: BoneCollection, _ chosen: Set<JointID>) -> some View {
        let members = Set(group.joints)
        return HStack(spacing: 8) {
            Menu {
                ForEach(BoneGroupColor.allCases) { color in
                    Button { edit(group, "Color Bone Group") { $0.color = color } } label: { Label(color.title, systemImage: group.color == color ? "checkmark" : "circle") }
                }
                Divider()
                Button("No Color") { edit(group, "Color Bone Group") { $0.color = nil } }.disabled(group.color == nil)
            } label: {
                Image(systemName: group.color == nil ? "circle.dashed" : "circle.fill").foregroundStyle(group.color?.swiftUI ?? .secondary)
                    .overlay { if group.color != nil { Image(systemName: "circle").foregroundStyle(.primary.opacity(0.45)) } }
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Choose a color").accessibilityLabel("Color of \(group.name)").accessibilityValue(group.color?.title ?? "None")
            if renaming == group.id {
                TextField("Name", text: $draft).textFieldStyle(.roundedBorder).focused($isTyping)
                    .onSubmit { finish(group) }.onExitCommand { renaming = nil }
                    .onChange(of: isTyping) { if !isTyping { finish(group) } }
                    .accessibilityIdentifier("macpoly.rig.groups.name")
            } else {
                Button { tool.combine(members, .replace, editor: editor) } label: {
                    HStack {
                        Text(group.name).lineLimit(1).fontWeight(!members.isEmpty && members == chosen ? .semibold : .regular)
                        Spacer(minLength: 4)
                        Text("\(group.joints.count)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(group.isHidden || members.isEmpty)
                .help(group.isHidden ? "Show the group to select its bones" : "Select these bones")
                .accessibilityLabel("\(group.name), \(group.joints.count) \(group.joints.count == 1 ? "bone" : "bones")")
            }
            Button { edit(group, group.isHidden ? "Show Bone Group" : "Hide Bone Group") { $0.isHidden.toggle() } } label: {
                Image(systemName: group.isHidden ? "eye.slash" : "eye").foregroundStyle(group.isHidden ? .secondary : .primary)
                    .frame(width: 20, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(group.isHidden ? "Show these bones" : "Hide these bones. They keep working")
            .accessibilityIdentifier("macpoly.rig.groups.visibility.\(group.id.uuidString)")
            .accessibilityLabel(group.isHidden ? "Show \(group.name)" : "Hide \(group.name)")
            Menu {
                Button("Rename…") { draft = group.name; renaming = group.id; isTyping = true }
                Button("Add Selected Bones") {
                    let rest = (tool.rig(editor)?.joints ?? []).map(\.id).filter { chosen.contains($0) && !members.contains($0) }
                    edit(group, "Add Bones to Group") { $0.joints += rest }
                }
                .disabled(chosen.isSubset(of: members))
                Button("Take Out Selected Bones") { edit(group, "Take Bones out of Group") { $0.joints.removeAll(where: chosen.contains) } }
                    .disabled(chosen.isDisjoint(with: members))
                Divider()
                Button("Delete Group", role: .destructive) { tool.changeGroups("Delete Bone Group", editor: editor) { try $0.removeBoneGroup(group.id) } }
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Rename, change or delete the group. Its bones stay").accessibilityLabel("More for \(group.name)")
        }
        .frame(height: 28)
    }

    private func finish(_ group: BoneCollection) {
        guard renaming == group.id else { return }
        renaming = nil
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if name != group.name { edit(group, "Rename Bone Group") { $0.name = name } }
    }

    private func edit(_ group: BoneCollection, _ label: String, _ change: @escaping (inout BoneCollection) -> Void) {
        tool.changeGroups(label, editor: editor) { try $0.editBoneGroup(group.id, change) }
    }
}

extension SkeletonResource {
    var hiddenGroupCount: Int { rigAuthoring?.collections.count { $0.isHidden && !$0.joints.isEmpty } ?? 0 }
}

extension RigTool {
    /// One step to undo. Bones that are hidden by it are no longer selected.
    func changeGroups(_ label: String, editor: DocumentEditorState, _ change: (inout SkeletonResource) throws -> Void) {
        guard editor.personMayEdit(), var rig = rig(editor) else { return }
        do {
            try change(&rig)
            guard editor.commit(.batch(commands: [.updateSkeleton(skeleton: rig)], label: label)) else { return }
            letGoOfHiddenBones(editor: editor)
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    /// Nobody should move a bone that cannot be seen.
    func letGoOfHiddenBones(editor: DocumentEditorState) {
        let hidden = rig(editor)?.hiddenBones ?? []
        if !bones.isDisjoint(with: hidden) { combine(hidden, .subtract, editor: editor) }
    }
}
