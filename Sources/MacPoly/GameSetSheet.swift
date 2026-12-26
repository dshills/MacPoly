import PolyCore
import SwiftUI

/// Describe a game, see the same pieces in three looks, and put the set you like into the project.
struct GameSetSheet: View {
    let editor: DocumentEditorState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.studioColors) private var colors
    @State private var text: String
    /// What the pictures show. It follows the text after a short pause.
    @State private var shown: String
    @State private var theme: GameSetTheme?
    @State private var look = GameSetLook.storybook
    @State private var seed = 1
    @AppStorage("macpoly.gameSet.island") private var onIsland = true
    @FocusState private var isWriting: Bool

    init(editor: DocumentEditorState, text: String = "") {
        self.editor = editor
        _text = State(initialValue: text)
        _shown = State(initialValue: text)
        let present = editor.snapshot.gameSetStyle?.name
        _look = State(initialValue: GameSetLook.allCases.first { $0.title == present } ?? .storybook)
    }

    private var present: GameSetMember? { editor.snapshot.gameSetPieces.first.flatMap { editor.snapshot.objects[$0]?.gameSet } }
    private var hasWords: Bool { !shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var brief: GameSetBrief { GameSetBrief(shown, theme: theme ?? (hasWords ? nil : present?.theme)) }
    private var isUnclear: Bool { hasWords && theme == nil && !GameSetTheme.allCases.contains { !Set($0.words).isDisjoint(with: brief.words) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Game Set").font(.title2.weight(.semibold))
                Text("Describe your game, then pick the look you like. All pieces share it.").foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                TextField("A cozy pirate island with barrels and a treasure chest", text: $text)
                    .textFieldStyle(.plain).font(.system(size: 15)).focused($isWriting)
                    .padding(.horizontal, 12).frame(height: 38)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .onSubmit { shown = text }
                    .accessibilityLabel("Describe your game").accessibilityIdentifier("macpoly.gameSet.text")
                Picker("Place", selection: $theme) {
                    Text("From the words").tag(GameSetTheme?.none)
                    Divider()
                    ForEach(GameSetTheme.allCases, id: \.self) { Text($0.title).tag(GameSetTheme?.some($0)) }
                }
                .fixedSize().accessibilityIdentifier("macpoly.gameSet.place")
            }
            HStack(alignment: .top, spacing: 14) { ForEach(GameSetLook.allCases, id: \.self) { card($0) } }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(line).foregroundStyle(isUnclear ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("macpoly.gameSet.pieces")
                Spacer(minLength: 0)
                Button("Other Shapes", systemImage: "dice") { seed += brief.pieces.count }
                    .help("The same pieces, each a little different")
            }
            HStack {
                if present != nil {
                    Button("Change Look Only", action: restyle).help("Give the set in this project the chosen look")
                        .accessibilityIdentifier("macpoly.gameSet.restyle")
                } else {
                    Toggle("Stand them on an island", isOn: $onIsland).help("Adds a small piece of ground and a camera, in a collection of their own")
                        .accessibilityIdentifier("macpoly.gameSet.island")
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(present == nil ? "Build Set" : "Add to Set", action: build).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("macpoly.gameSet.build")
            }
        }
        .padding(22).frame(width: 860)
        .onAppear { isWriting = true }
        .task(id: text) {
            // Pictures wait until the typing stops.
            guard (try? await Task.sleep(for: .milliseconds(450))) != nil else { return }
            shown = text
        }
    }

    private var line: String {
        if isUnclear { return "No place in these words is one that MacPoly has pieces for yet, so this is a forest. Choose a place beside the text." }
        let names = brief.pieces.map { $0.title.lowercased() }.formatted(.list(type: .and))
        return "\(brief.theme.title): \(names)."
    }

    private func card(_ choice: GameSetLook) -> some View {
        let brief = brief, seed = seed, isChosen = look == choice
        let key = "gameSet.\(choice.rawValue).\(brief.theme.rawValue).\(brief.pieces.map(\.rawValue).joined(separator: "-")).\(seed)"
        return Button { look = choice } label: {
            VStack(alignment: .leading, spacing: 8) {
                StudioThumbnail(key: key, group: "gameSet.\(choice.rawValue)", symbol: "square.3.layers.3d", fills: true) {
                    .photo({ try DocumentSnapshot.gameSetPreview(brief, style: GameSetStyle(choice, in: brief.theme), seed: seed) }, aspect: 4 / 3)
                }
                .frame(height: 196)
                .background(Color.primary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isChosen ? colors.accent : Color.primary.opacity(0.09), lineWidth: isChosen ? 3 : 1) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.title).font(.headline)
                    Text(choice.summary).font(.callout).foregroundStyle(.secondary).lineLimit(3, reservesSpace: true).multilineTextAlignment(.leading)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.title).accessibilityHint(choice.summary).accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("macpoly.gameSet.look.\(choice.rawValue)")
    }

    private func build() {
        // The words count as they are, also when Return comes before the pictures.
        shown = text
        let brief = GameSetBrief(text, theme: theme ?? (text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? present?.theme : nil))
        if editor.addGameSet(brief, look: look, seed: seed, onIsland: onIsland && present == nil) { dismiss() }
    }

    private func restyle() { if editor.changeGameSetLook(look) { dismiss() } }
}

extension DocumentEditorState {
    func beginGameSet() {
        guard personMayEdit() else { return }
        guard !snapshot.isReadOnly, !hasActivePreview else { return reportTransientError("Finish the current edit first.") }
        showGameSet = true
    }

    @discardableResult
    func addGameSet(_ brief: GameSetBrief, look: GameSetLook, seed: Int = 1, onIsland: Bool = false) -> Bool {
        finish { try $0.gameSetCommand(brief, style: GameSetStyle(look, in: brief.theme), seed: seed, onIsland: onIsland) }
    }

    @discardableResult
    func changeGameSetLook(_ look: GameSetLook) -> Bool {
        finish { scene in
            guard let theme = scene.gameSetPieces.first.flatMap({ scene.objects[$0]?.gameSet?.theme }) else { throw PolyCoreError.invalidOperation("There is no game set in this project yet.") }
            return try scene.gameSetLookCommand(GameSetStyle(look, in: theme))
        }
    }

    private func finish(_ make: (DocumentSnapshot) throws -> MadeGameSet) -> Bool {
        do {
            let made = try make(snapshot)
            guard commit(made.command) else { return false }
            updateSelection { $0 = SelectionState(selectedObjectIDs: made.objectIDs, activeObjectID: made.objectIDs.first) }
            // Plain gray would hide what the look is about.
            if shadingMode == .solid { shadingMode = .materialPreview; reevaluateScene() }
            frameSelection()
            if !made.notes.isEmpty { statusBannerMessage = made.notes.joined(separator: " ") }
            return true
        } catch { reportTransientError(error.localizedDescription); return false }
    }
}
