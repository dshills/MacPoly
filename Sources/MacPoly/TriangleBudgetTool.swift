import PolyCore
import PolyEvaluation
import SwiftUI

/// What the Triangle Budget panel shows while the canvas shows the result.
public struct TriangleBudgetSession: Sendable, Equatable {
    public let objectID: ObjectID
    public var budget: TriangleBudget
    public let before: Int
    /// Triangles of the result in the canvas, or nil until the first one is there.
    public var after: Int?
    public var notes: [String] = []
    /// Counts the changes, so that only the latest answer is shown.
    var turn = 0
    var isWorking = true
    var appliesWhenReady = false
    var typed = ""
    /// The smallest number that works, after one that does not.
    var smallest: Int?
    var showsTriangles = true
}

extension DocumentEditorState {
    public func beginTriangleBudget() {
        guard !hasActivePreview else { reportTransientError("Apply or cancel the active preview first."); return }
        guard let id = selection.activeObjectID else { reportTransientError("Select a mesh first."); return }
        if let reason = snapshot.refusesTriangleBudget(id) { reportTransientError(reason); return }
        guard let data = snapshot.objects[id]?.kind.meshData, let before = snapshot.meshes[data.meshID]?.triangleCount else { return }
        guard before > TriangleBudget.range.lowerBound else { reportTransientError("This mesh already has only \(before) triangles."); return }
        guard case .success = history.beginPreview(label: "Triangle Budget") else { return }
        // Something that is clearly fewer, and one of the usual numbers when that fits.
        let start = TriangleBudget.usual.last { $0 * 2 <= before } ?? max(TriangleBudget.range.lowerBound, before / 2)
        modalSession = .budget(TriangleBudgetSession(objectID: id, budget: TriangleBudget(triangles: start), before: before))
        runTriangleBudget()
    }

    func changeTriangleBudget(_ change: (inout TriangleBudget) -> Void) {
        guard case .budget(var session) = modalSession else { return }
        let old = session.budget
        change(&session.budget)
        session.budget.triangles = min(session.before, max(TriangleBudget.range.lowerBound, session.budget.triangles))
        guard session.budget != old else { return }
        modalSession = .budget(session)
        runTriangleBudget()
    }

    func showBudgetTriangles(_ on: Bool) {
        guard case .budget(var session) = modalSession else { return }
        session.showsTriangles = on
        modalSession = .budget(session)
    }

    /// True when the number cannot be reached, so there is nothing to apply.
    var isBudgetRefused: Bool {
        guard case .budget(let session) = modalSession else { return false }
        return !session.isWorking && editPreviewError != nil
    }

    /// Digits in the canvas set the number.
    func typeTriangleBudget(_ characters: String, isDelete: Bool) {
        guard case .budget(var session) = modalSession else { return }
        if isDelete { session.typed = String(session.typed.dropLast()) }
        else if let next = characters.first, next.isASCII, next.isNumber, session.typed.count < 7 { session.typed.append(next) }
        else { return }
        modalSession = .budget(session)
        if let number = Int(session.typed), number >= TriangleBudget.range.lowerBound { changeTriangleBudget { $0.triangles = number } }
    }

    /// Works beside the canvas, so that a slider stays smooth on a large mesh.
    private func runTriangleBudget() {
        guard case .budget(var session) = modalSession else { return }
        session.turn += 1
        session.isWorking = true
        modalSession = .budget(session)
        editPreviewError = nil
        let scene = history.committedSnapshot, turn = session.turn, token = history.request, budget = session.budget, id = session.objectID
        previewJob?.cancel()
        previewJob = Task { @MainActor [weak self] in
            // A drag sends many numbers. Only the one it rests on for a moment is worth the work.
            try? await Task.sleep(for: .milliseconds(turn == 1 ? 0 : 25))
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) { Result { try scene.triangleBudget(budget, for: id, poses: scene.budgetPoses(for: id)) } }.value
            guard !Task.isCancelled, let self, case .budget(var now) = self.modalSession, now.turn == turn else { return }
            now.isWorking = false
            switch result {
            case .success(let made):
                switch self.history.updatePreview(command: made.command, for: token) {
                case .success:
                    now.smallest = nil
                    now.after = made.after
                    now.notes = made.notes
                    self.editPreviewError = nil
                    self.statusBannerMessage = nil
                case .failure(let error): self.failTriangleBudget(error.localizedDescription, &now)
                }
            case .failure(let error):
                self.failTriangleBudget(error.localizedDescription, &now)
                now.smallest = (error as? TriangleBudget.Refusal)?.smallest
            }
            let applies = now.appliesWhenReady && self.editPreviewError == nil
            now.appliesWhenReady = false
            self.modalSession = .budget(now)
            self.reevaluateScene()
            if applies { _ = self.commitModalSession() }
        }
    }

    private func failTriangleBudget(_ message: String, _ session: inout TriangleBudgetSession) {
        editPreviewError = message
        statusBannerMessage = nil
        session.after = nil
        session.smallest = nil
        session.notes = []
        history.invalidatePreviewResult(for: history.request)
    }

    /// True when Apply has to wait for the count that is still being worked out.
    func holdsTriangleBudget() -> Bool {
        guard case .budget(var session) = modalSession, session.isWorking else { return false }
        session.appliesWhenReady = true
        modalSession = .budget(session)
        return true
    }
}

extension TriangleBudgetSession {
    static func count(_ number: Int) -> String { number.formatted(.number) }

    var summary: String {
        guard let after else { return isWorking ? "Working…" : smallest.map { "Smallest is \(Self.count($0))" } ?? "\(Self.count(before)) triangles" }
        return "\(Self.count(before)) → \(Self.count(after)) triangles"
    }
}

struct TriangleBudgetControls: View {
    let editor: DocumentEditorState
    let session: TriangleBudgetSession

    private var budget: TriangleBudget { session.budget }
    private var choices: [TriangleBudget.Choice] { editor.committedSnapshot.budgetChoices(for: session.objectID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            count
            number
            if !choices.isEmpty { protection }
            Toggle("Show triangles", isOn: Binding(get: { session.showsTriangles }, set: { editor.showBudgetTriangles($0) }))
                .accessibilityIdentifier("macpoly.budget.showTriangles")
            Toggle("Keep left and right alike", isOn: Binding(get: { budget.symmetric }, set: { on in editor.changeTriangleBudget { $0.symmetric = on } }))
                .help("A shape that is alike on both sides stays that way.")
                .accessibilityIdentifier("macpoly.budget.symmetric")
            if let problem = editor.editPreviewError {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.caption)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("macpoly.budget.problem")
                if let smallest = session.smallest {
                    Button("Use \(TriangleBudgetSession.count(smallest))") { editor.changeTriangleBudget { $0.triangles = smallest } }
                        .controlSize(.small).accessibilityIdentifier("macpoly.budget.useSmallest")
                }
            }
            ForEach(session.notes, id: \.self) { note in
                Label(note, systemImage: "info.circle").foregroundStyle(.secondary).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var count: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(TriangleBudgetSession.count(session.after ?? session.before)).font(.system(size: 26, weight: .semibold).monospacedDigit())
                .opacity(session.isWorking ? 0.45 : 1)
                .accessibilityIdentifier("macpoly.budget.count")
            Text("triangles").foregroundStyle(.secondary)
            Spacer()
            Text("was \(TriangleBudgetSession.count(session.before))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private var number: some View {
        // Each step along the slider takes away the same share, so small numbers are as easy to reach as large ones.
        let low = log(Double(min(50, session.before))), high = log(Double(session.before))
        let value = Binding(get: { budget.triangles }, set: { new in editor.changeTriangleBudget { $0.triangles = new } })
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Slider(value: Binding(get: { log(Double(budget.triangles)) }, set: { place in
                    let exact = exp(place), step = pow(10, max(0, floor(log10(exact)) - 1))
                    value.wrappedValue = Int((exact / step).rounded() * step)
                }), in: low...max(high, low + 0.01)).accessibilityLabel("Triangles").accessibilityIdentifier("macpoly.budget.slider")
                TextField("Triangles", value: value, format: .number).textFieldStyle(.roundedBorder).frame(width: 76).multilineTextAlignment(.trailing)
                    .accessibilityLabel("Number of triangles").accessibilityIdentifier("macpoly.budget.number")
            }
            HStack(spacing: 6) {
                ForEach(TriangleBudget.usual.filter { $0 < session.before }, id: \.self) { usual in
                    BudgetChip(title: TriangleBudgetSession.count(usual), isOn: budget.triangles == usual) { value.wrappedValue = usual }
                        .accessibilityIdentifier("macpoly.budget.usual.\(usual)")
                }
                BudgetChip(title: "Half", isOn: budget.triangles == session.before / 2) { value.wrappedValue = session.before / 2 }
            }
        }
    }

    private var protection: some View {
        let usual = choices.filter(\.isUsual), rest = choices.filter { !$0.isUsual }
        // A part from the menu joins the others once it is chosen.
        let shown = usual + rest.filter { $0.parts.isSubset(of: budget.protected) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Keep more detail in").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if !rest.isEmpty {
                    Menu("Other Part") { ForEach(rest) { choice in Toggle(choice.title, isOn: isOn(choice)) } }
                        .menuStyle(.borderlessButton).fixedSize().accessibilityIdentifier("macpoly.budget.otherPart")
                }
            }
            if !shown.isEmpty {
                BudgetChips(spacing: 6) {
                    ForEach(shown) { choice in
                        BudgetChip(title: choice.title, isOn: isOn(choice).wrappedValue) { isOn(choice).wrappedValue.toggle() }
                            .accessibilityIdentifier("macpoly.budget.part.\(choice.title)")
                    }
                }
            }
            if !budget.protected.isEmpty {
                StudioSlider(title: "How much", value: budget.protection, range: 0...1, format: { $0 >= 0.995 ? "All" : "\(Int(($0 * 100).rounded()))%" }) { new in
                    editor.changeTriangleBudget { $0.protection = new > 0.985 ? 1 : new }
                }
                .help("At the far right these parts stay exactly as they are.")
            }
        }
    }

    private func isOn(_ choice: TriangleBudget.Choice) -> Binding<Bool> {
        Binding(get: { choice.parts.isSubset(of: budget.protected) }, set: { on in
            editor.changeTriangleBudget { if on { $0.protected.formUnion(choice.parts) } else { $0.protected.subtract(choice.parts) } }
        })
    }
}

private struct BudgetChip: View {
    let title: String
    let isOn: Bool
    let press: () -> Void
    @Environment(\.studioColors) private var colors

    var body: some View {
        Button(action: press) {
            Text(title).font(.system(size: 12, weight: isOn ? .semibold : .regular)).lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(isOn ? colors.accent.opacity(0.22) : Color.primary.opacity(0.07), in: Capsule())
                .overlay(Capsule().strokeBorder(isOn ? colors.accent : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Chips one after another, on as many lines as they need.
private struct BudgetChips: Layout {
    let spacing: CGFloat

    private func places(_ views: Subviews, width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points = [CGPoint](), x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in views {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            line = max(line, size.height)
        }
        return (points, CGSize(width: widest, height: y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { places(subviews, width: proposal.width ?? .infinity).size }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, places(subviews, width: bounds.width).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}
