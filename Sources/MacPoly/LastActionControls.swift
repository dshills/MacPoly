import AppKit
import PolyCore
import SwiftUI

/// Remembers the newest action, so that its values can be corrected and it can be made again.
@MainActor
@Observable
final class LastActionTool {
    /// The last action that can be repeated, even when other steps came after it.
    private(set) var action: LastAction?
    private(set) var step: UInt64?
    /// Why the last correction was refused.
    var problem: String?
    /// The card was closed for this step.
    var closedStep: UInt64?
    var showsAll = false
    /// Each new value opens the history list.
    var historyRequests = 0
    /// Each new value gives the keyboard back to the canvas.
    var focusRequests = 0
    /// The mesh tool that is being tried out. It becomes the action when it is applied.
    @ObservationIgnored var preview: MeshEditOperation?
    @ObservationIgnored var objectPreview: (request: MeshEditTransform, ids: [ObjectID])?
    @ObservationIgnored var isJumping = false

    func remember(_ action: LastAction?, step: UInt64?) {
        problem = nil
        guard let action else { return }
        self.action = action
        self.step = step
        showsAll = false
    }

    func corrected(_ action: LastAction, step: UInt64?) {
        self.action = action
        if closedStep == self.step { closedStep = step }
        self.step = step
        problem = nil
    }
}

extension DocumentEditorState {
    /// The action whose values can be changed now. Nil after something else changed the project.
    var adjustableAction: LastAction? {
        _ = snapshot.revision
        guard !hasActivePreview, !snapshot.isReadOnly, let action = lastAction.action, !action.fields.isEmpty,
              let step = lastAction.step, step == history.newestStep else { return nil }
        return action
    }

    func adjustLastAction(_ field: String, to value: Double) {
        guard let action = adjustableAction, let step = lastAction.step else {
            reportTransientError("There is nothing to adjust. Use a mesh tool or add something first.")
            return
        }
        do { try correct(action.setting(field, to: value), step: step) } catch { lastAction.problem = error.localizedDescription }
    }

    /// Throws when the tool cannot work with the new values. The scene then stays as it is.
    func correct(_ action: LastAction, step: UInt64) throws {
        paint.finish()
        switch history.replaceNewestStep(step, with: { try action.command(in: $0, selection: $1) }) {
        case .committed:
            lastAction.corrected(action, step: history.newestStep)
            statusBannerMessage = nil
            showCommittedScene()
        case .requiresConfirmation(let warning): throw PolyCoreError.invalidOperation(warning.message)
        case .failed(let error): throw error
        }
    }

    func repeatLastAction() {
        do { try repeatLastActionThrowing() } catch { reportTransientError(error.localizedDescription) }
    }

    func repeatLastActionThrowing() throws {
        guard !hasActivePreview else { throw PolyCoreError.invalidPreviewState("Apply or cancel the active preview first.") }
        guard let last = lastAction.action else {
            throw PolyCoreError.invalidOperation("There is nothing to repeat yet. Use a mesh tool or add something first.")
        }
        let next = try last.again(selection: selection, worldMatrices: currentPacket?.worldMatrices ?? [:], pivot: repeatPivot)
        let command = try next.command(in: snapshot, selection: selection)
        if commit(command) { lastAction.remember(next, step: history.newestStep) }
    }

    /// Runs a mesh tool on the whole active object from Object mode.
    func applyToWholeObject(_ operation: MeshEditOperation, label: String) {
        guard !hasActivePreview else { reportTransientError("Apply or cancel the active preview first."); return }
        do {
            let action = try LastAction(operation, label: label, wholeObject: true)
            if commit(try action.command(in: snapshot, selection: selection)) {
                lastAction.remember(action, step: history.newestStep)
                let faces = activeObject?.kind.meshData.flatMap { snapshot.meshes[$0.meshID]?.faceCount } ?? 0
                statusBannerMessage = "\(label) applied (\(faces) faces)."
            }
        } catch { reportTransientError(error.localizedDescription) }
    }

    /// Adds a ready-made shape that stands on the ground.
    func addShape(_ shape: GeneratedShape, name: String, title: String, materials: [MaterialResource] = [], label: String? = nil) {
        do {
            let id = MeshID(), unique = makeUniqueName(name)
            let object = SceneObject(name: unique, collectionID: snapshot.rootCollectionID,
                                     transform: Transform(translation: SIMD3(0, shape.restHeight, 0)),
                                     kind: .mesh(MeshObjectData(meshID: id, materialSlots: materials.isEmpty ? [nil] : materials.map(\.id))))
            let add = DocumentCommand.addObject(object: object, mesh: try shape.makeMesh(id: id), meshName: "\(unique)Mesh")
            let command = materials.isEmpty ? add
                : .batch(commands: materials.map { .createMaterial(material: $0) } + [add], label: label ?? "Add \(title)")
            if commit(command) { lastAction.remember(LastAction(command, shape: shape), step: history.newestStep) }
        } catch { reportTransientError("\(title) failed: \(error.localizedDescription)") }
    }

    // MARK: History

    /// Goes to the state after the first `count` steps, back or forward.
    func goToHistory(step count: Int) {
        guard !hasActivePreview else { reportTransientError("Apply or cancel the active preview first."); return }
        guard count != history.undoCount else { return }
        paint.finish()
        lastAction.isJumping = true
        while history.undoCount > count {
            let before = history.undoCount
            if let undoManager, undoManager.canUndo { undoManager.undo() } else { _ = history.undo() }
            if history.undoCount == before { break }
        }
        while history.undoCount < count {
            let before = history.undoCount
            if let undoManager, undoManager.canRedo { undoManager.redo() } else { _ = history.redo() }
            if history.undoCount == before { break }
        }
        lastAction.isJumping = false
        showCommittedScene()
    }

    func showHistory() {
        Task { @MainActor [weak self] in
            await Task.yield() // Let the command palette finish dismissing.
            self?.lastAction.historyRequests += 1
        }
    }

    func toggleAdjustCard() {
        guard adjustableAction != nil else {
            reportTransientError("There is nothing to adjust. Use a mesh tool or add something first.")
            return
        }
        lastAction.closedStep = lastAction.closedStep == lastAction.step ? nil : lastAction.step
    }
}

/// The values of the action that was just made, in the place where the running tool shows them.
struct LastActionCard: View {
    let editor: DocumentEditorState
    @Environment(\.studioColors) private var colors

    var body: some View {
        if let action = editor.adjustableAction, editor.lastAction.closedStep != editor.lastAction.step {
            let fields = action.fields, few = 4
            let shown = editor.lastAction.showsAll || fields.count <= few + 1 ? fields : Array(fields.prefix(few))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3").foregroundStyle(colors.accent)
                    Text(action.label).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    Button { editor.repeatLastAction() } label: { Image(systemName: "repeat") }
                        .disabled(!action.canRepeat).help("Do this again (.)").accessibilityLabel("Repeat Last")
                        .accessibilityIdentifier("macpoly.adjust.repeat")
                    Button { editor.toggleAdjustCard() } label: { Image(systemName: "xmark") }
                        .help("Close. Press , to bring it back").accessibilityLabel("Close")
                        .accessibilityIdentifier("macpoly.adjust.close")
                }
                .buttonStyle(.plain)
                ForEach(shown) { field in
                    ActionFieldRow(field: field, unit: editor.snapshot.displayUnit, finished: { editor.lastAction.focusRequests += 1 }) {
                        editor.adjustLastAction(field.id, to: $0)
                    }
                }
                if shown.count < fields.count {
                    Button("More") { editor.lastAction.showsAll = true }
                        .buttonStyle(.plain).foregroundStyle(colors.accent).font(.system(size: 11.5))
                        .accessibilityIdentifier("macpoly.adjust.more")
                }
                if let problem = editor.lastAction.problem {
                    Text(problem).font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("macpoly.adjust.problem")
                }
            }
            .controlSize(.small)
            .padding(10)
            .frame(width: 232)
            .studioGlassPanel(cornerRadius: 11)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Adjust \(action.label)")
            .accessibilityIdentifier("macpoly.viewport.adjustCard")
        }
    }
}

/// One number, switch or choice, with a field to type in and steps to click.
struct ActionFieldRow: View {
    let field: ActionField
    let unit: LengthUnit
    var prefix = "macpoly.adjust"
    /// After Return.
    var finished: @MainActor () -> Void = {}
    let change: @MainActor (Double) -> Void
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(field.title).font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            switch field.kind {
            case .toggle:
                Toggle(field.title, isOn: Binding(get: { field.value > 0.5 }, set: { change($0 ? 1 : 0) }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden().accessibilityIdentifier(identifier)
            case .choice(let names):
                Picker(field.title, selection: Binding(get: { Int(field.value) }, set: { change(Double($0)) })) {
                    ForEach(Array(names.enumerated()), id: \.offset) { Text($0.element).tag($0.offset) }
                }
                .labelsHidden().fixedSize().accessibilityIdentifier(identifier)
            default:
                TextField(field.title, text: $text)
                    .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).monospacedDigit()
                    .frame(width: 78).labelsHidden().focused($isFocused)
                    .onSubmit { apply(); finished() }
                    .onChange(of: isFocused) { _, now in if !now { apply() } }
                    .accessibilityLabel(field.title).accessibilityIdentifier(identifier)
                Stepper(field.title, onIncrement: { nudge(1) }, onDecrement: { nudge(-1) }).labelsHidden()
                    .accessibilityIdentifier(identifier + ".step")
            }
        }
        .onAppear { text = written }
        .onChange(of: field) { text = written }
        .onChange(of: unit) { text = written }
    }

    private var identifier: String { "\(prefix).\(field.id)" }

    private var written: String {
        switch field.kind {
        case .length: unit.format(field.value)
        case .angle: number(field.value, 2) + "°"
        case .count: String(Int(field.value))
        default: number(field.value, 3)
        }
    }

    private func number(_ value: Double, _ digits: Int) -> String { value.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never)) }

    private func apply() {
        guard text != written else { return }
        let plain = text.replacingOccurrences(of: "°", with: "").trimmingCharacters(in: .whitespaces)
        let value: Double? = field.kind == .length ? LengthUnit.parse(plain, defaultUnit: unit)
            : (try? Double(plain, format: .number)) ?? Double(plain)
        guard let value, value.isFinite else { text = written; return }
        change(value)
        // The value can have been moved into its range, or refused.
        text = written
    }

    /// Lengths step by a round part of their own size, so a small bevel and a large house both feel right.
    private func nudge(_ direction: Double) {
        let step: Double = switch field.kind {
        case .count: 1
        case .angle: 5
        case .length: pow(10, (log10(max(abs(field.value), 0.01)) - 0.3).rounded(.down)) / 2
        default: 0.05
        }
        change(((field.value / step).rounded() + direction) * step)
    }
}

/// Every step of this session. A click goes there and keeps the later steps until something new is done.
struct HistoryPanel: View {
    let editor: DocumentEditorState
    @Environment(\.studioColors) private var colors

    var body: some View {
        let _ = editor.snapshot.revision
        let labels = editor.history.stepLabels
        let steps = ["Opened"] + labels.undo + labels.redo
        StudioPanelFrame("History", subtitle: steps.count == 1 ? "Your steps appear here. Click one later to go back to it."
                         : "Click a step to go back to it. Later steps stay until you change something.", width: 300) {
            if steps.count > 1 {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(steps.enumerated()), id: \.offset) { index, label in row(label, index, now: labels.undo.count) }
                        }
                    }
                    .frame(height: min(320, CGFloat(steps.count) * 28))
                    .onAppear { reader.scrollTo(labels.undo.count, anchor: .center) }
                }
            }
        }
        .accessibilityIdentifier("macpoly.history.panel")
    }

    private func row(_ label: String, _ index: Int, now: Int) -> some View {
        Button { editor.goToHistory(step: index) } label: {
            HStack(spacing: 8) {
                Image(systemName: index == now ? "circle.inset.filled" : "circle").font(.system(size: 9))
                    .foregroundStyle(index == now ? colors.accent : .secondary)
                Text(label).font(.system(size: 12, weight: index == now ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(index > now ? .secondary : .primary)
            .padding(.horizontal, 8).frame(height: 26)
            .background(index == now ? colors.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).id(index)
        .accessibilityIdentifier("macpoly.history.step.\(index)")
        .accessibilityAddTraits(index == now ? .isSelected : [])
        .help(index > now ? "Undone. Click to do it again" : index == now ? "You are here" : "Go back to here")
    }
}

extension StudioWindowController {
    @objc func lastActionMenuAction(_ sender: NSMenuItem) {
        (sender.representedObject as? String).map(state.executeCommand(id:))
    }

    func validateLastActionItem(_ item: NSMenuItem) -> Bool {
        guard window?.attachedSheet == nil else { return false }
        switch item.representedObject as? String {
        case "edit.repeatLast":
            let action = state.lastAction.action
            item.title = action.map { "Repeat \($0.label) (.)" } ?? "Repeat Last (.)"
            return action?.canRepeat == true && !state.hasActivePreview && !state.snapshot.isReadOnly
        case "edit.adjustLast":
            item.state = state.adjustableAction != nil && state.lastAction.closedStep != state.lastAction.step ? .on : .off
            return state.adjustableAction != nil
        default: return true
        }
    }
}

extension MainMenuBuilder {
    static func addLastActionItems(to menu: NSMenu) {
        for (id, title) in [("edit.repeatLast", "Repeat Last (.)"), ("edit.adjustLast", "Adjust Last Action (,)"), ("edit.history", "History…")] {
            let item = menu.addItem(withTitle: title, action: #selector(StudioWindowController.lastActionMenuAction(_:)), keyEquivalent: id == "edit.history" ? "z" : "")
            if id == "edit.history" { item.keyEquivalentModifierMask = [.command, .option] }
            item.representedObject = id
        }
    }
}
