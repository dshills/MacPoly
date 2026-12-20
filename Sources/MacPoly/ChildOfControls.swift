import SwiftUI
import PolyCore
import PolyEvaluation

struct ChildOfControls: View {
    let editor: DocumentEditorState
    let owner: ObjectID
    let constraint: ObjectConstraint
    let target: ObjectID
    let inverse: ChildOfInverse
    let choices: [SceneObject]

    static func bind(editor: DocumentEditorState, owner: ObjectID, target: ObjectID,
                     existing: ObjectConstraint? = nil) {
        do {
            let inverse = try ChildOfMotion.inverse(snapshot: editor.snapshot, target: target,
                clipID: editor.activeClip?.id, frame: editor.currentFrame)
            let kind = ObjectConstraintKind.childOf(targetObjectID: target, inverse: inverse)
            if var updated = existing {
                updated.kind = kind
                _ = editor.commit(.updateConstraint(objectID: owner, constraint: updated))
            } else {
                _ = editor.commit(.addConstraint(objectID: owner, constraint: ObjectConstraint(kind: kind)))
            }
        } catch {
            editor.statusBannerMessage = error.localizedDescription
        }
    }

    private func update(_ target: ObjectID, inverse: ChildOfInverse) {
        var updated = constraint
        updated.kind = .childOf(targetObjectID: target, inverse: inverse)
        _ = editor.commit(.updateConstraint(objectID: owner, constraint: updated))
    }

    var body: some View {
        Picker("Target", selection: Binding(get: { target }, set: { update($0, inverse: inverse) })) {
            ForEach(choices, id: \.id) { object in Text(object.name).tag(object.id) }
        }
        .help("Changing the target keeps the saved inverse. Use Set Inverse to bind the new target at this frame.")
        .accessibilityIdentifier("macpoly.inspector.childOfTarget")
        HStack {
            Button("Set Inverse") {
                Self.bind(editor: editor, owner: owner, target: target, existing: constraint)
            }
            .help("Cancel the target’s world transform at frame \(editor.currentFrame).")
            Button("Clear Inverse") { update(target, inverse: .identity) }
                .disabled(inverse == .identity)
                .help("Apply the full target transform without a bind offset.")
        }
        .controlSize(.small)
        if editor.snapshot.propertyAnimation?.curves.contains(where: {
            $0.target == AnimatedPath(owner.rawValue, .constraintInfluence, element: constraint.id)
        }) == true {
            Text("Influence keys are in Properties and Drivers.")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}
