import PolyCore
import SwiftUI

/// The one place for the face of a character: ready looks, and sliders for its shape that show while they move.
struct FaceSection: View {
    let editor: DocumentEditorState
    let object: SceneObject
    @State private var group = FaceShape.groups[1].title
    @State private var shaping = FaceShaping()

    var body: some View {
        if let figure = object.figure {
            let face = shaping.draft ?? figure.face
            let groups = face.style == .anime ? FaceShape.groups : Self.natural
            StudioSection("Face", systemImage: "face.smiling", open: true, identifier: "macpoly.inspector.face") {
                VStack(alignment: .leading, spacing: 10) {
                    if face.style == .anime {
                        HStack(spacing: 6) { ForEach(FaceLook.allCases) { look($0) } }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 6)], spacing: 6) {
                            ForEach(FaceShape.Preset.allCases) { preset in
                                Button {
                                    shaping.change(object.id, in: editor) { $0 = preset.face }
                                } label: {
                                    Text(preset.title).frame(maxWidth: .infinity)
                                }
                                .controlSize(.small).help(preset.help + ". This moves all sliders below. Undo brings your settings back.").accessibilityIdentifier("macpoly.face.preset.\(preset.rawValue)")
                            }
                        }
                    }
                    Picker("Part of the face", selection: $group) { ForEach(groups, id: \.title) { Text($0.title).tag($0.title) } }
                        .pickerStyle(.segmented).labelsHidden().controlSize(.small).accessibilityIdentifier("macpoly.face.part")
                    ForEach(groups.first { $0.title == group }?.settings ?? []) { setting in
                        StudioSlider(title: setting.title, value: face[setting], range: -1...1, dragging: { shaping.drag($0, object.id, in: editor) },
                                     format: { "\($0 > 0.004 ? "+" : "")\(Int(($0 * 100).rounded()))" }) { value in
                            // The middle is easy to find again.
                            shaping.change(object.id, in: editor) { $0[setting] = abs(value) < 0.03 ? 0 : value }
                        }
                        .help(setting.help).accessibilityIdentifier("macpoly.face.\(setting.rawValue)")
                    }
                    HStack {
                        if face.style == .anime {
                            StudioHint("Smirk and Fierce move the sliders of the same name beside the face. The others turn the eyes and open the mouth.")
                        } else {
                            StudioHint("Shape the fitted face. Use shape keys to animate it.")
                        }
                        Spacer(minLength: 4)
                        Button("Reset \(group)") { shaping.change(object.id, in: editor) { face in for s in groups.first(where: { $0.title == group })?.settings ?? [] { face[s] = 0 } } }
                            .controlSize(.small).disabled((groups.first { $0.title == group }?.settings ?? []).allSatisfy { face[$0] == 0 })
                            .help("Bring these settings back to the middle").accessibilityIdentifier("macpoly.face.reset")
                    }
                }
                .disabled(object.locked)
            }
        } else if isPlainPerson {
            StudioSection("Face", systemImage: "face.smiling", open: true, identifier: "macpoly.inspector.face.plain") {
                VStack(alignment: .leading, spacing: 8) {
                    StudioHint("The sliders for eyes, nose, mouth and chin come with an anime figure.")
                    Button("Add an Anime Figure", systemImage: "plus") { editor.addAnimeFigure() }
                        .controlSize(.small).help("Puts one beside this figure and selects it. Its face sliders are here at once.").accessibilityIdentifier("macpoly.face.addAnime")
                }
            }
        }
    }

    private static let natural: [(title: String, settings: [FaceShape.Setting])] = [
        ("Face", [.faceLength, .faceWidth, .jaw, .chin, .cheeks]),
        ("Eyes", [.eyeHeight, .eyeWidth, .eyeTilt, .eyeSpacing, .eyeLevel]),
        ("Nose", [.noseSize, .noseLevel]), ("Mouth", [.mouthWidth, .mouthLevel, .lips])
    ]

    /// A person with bones whose face came without settings.
    private var isPlainPerson: Bool {
        let scene = editor.snapshot
        guard object.garment == nil, object.hair == nil, let rig = object.kind.meshData?.skinBinding?.skeletonID, scene.wearer(following: rig) == object.id, let bones = scene.skeletons[rig] else { return false }
        return (try? HumanBones(bones)) != nil
    }

    private func look(_ look: FaceLook) -> some View {
        let state = editor.snapshot.faceExpression(of: object.id)
        let isOn = state?.look == look
        var title = look.title
        if isOn, look != .calm, let amount = state?.amount, amount < 1 {
            title += " " + amount.formatted(.percent.precision(.fractionLength(0)))
        }
        return Button {
            do { _ = editor.commit(try editor.snapshot.faceLookCommand(look, on: object.id)) } catch { editor.reportTransientError(error.localizedDescription) }
        } label: {
            Text(title).lineLimit(1).minimumScaleFactor(0.85).font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity).frame(height: 26)
                .background(isOn ? Color.accentColor.opacity(0.28) : Color.primary.opacity(0.06), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).help(look == .calm ? "Bring every face slider back to its middle" : "Give the face this look. Its slider beside the face makes it weaker or animates it.")
        .accessibilityAddTraits(isOn ? .isSelected : []).accessibilityIdentifier("macpoly.face.look.\(look.rawValue)")
    }
}

/// Follows a slider with the real face. A detailed face takes a moment, so only the newest settings are worked out, away from the main thread.
@MainActor @Observable
final class FaceShaping {
    /// The numbers that the sliders show while the face catches up.
    private(set) var draft: FaceShape?
    @ObservationIgnored private var isDragging = false
    @ObservationIgnored private var isWorking = false
    @ObservationIgnored private var isInDrag = false

    func drag(_ moves: Bool, _ id: ObjectID, in editor: DocumentEditorState) {
        isDragging = moves
        if moves, !isInDrag { isInDrag = true; editor.sharing.drag(true, in: editor) } else if !moves { finish(in: editor) }
    }

    func change(_ id: ObjectID, in editor: DocumentEditorState, _ edit: (inout FaceShape) -> Void) {
        guard var face = draft ?? editor.snapshot.objects[id]?.figure?.face else { return }
        let old = face
        edit(&face)
        guard face != old else { return }
        draft = face
        work(id, in: editor)
    }

    private func finish(in editor: DocumentEditorState) {
        guard !isDragging, !isWorking else { return }
        if isInDrag { isInDrag = false; editor.sharing.drag(false, in: editor) }
        draft = nil
    }

    private func work(_ id: ObjectID, in editor: DocumentEditorState) {
        guard !isWorking, let face = draft else { return }
        isWorking = true
        // Worked out from the stored scene, so that the steps of a drag do not add up.
        let scene = editor.committedSnapshot
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try scene.faceCommand(face, on: id) } }.value
            isWorking = false
            guard editor.committedSnapshot.revision == scene.revision else { draft = nil; return finish(in: editor) }
            switch result {
            case .success(let command): _ = editor.sharing.run(command, in: editor)
            case .failure(let error):
                editor.reportTransientError(error.localizedDescription)
                draft = nil
            }
            if let draft, draft != face { work(id, in: editor) } else { finish(in: editor) }
        }
    }
}
