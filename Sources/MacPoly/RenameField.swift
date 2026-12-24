import SwiftUI

/// A name being changed in place. Return keeps it, and so does going on somewhere else. Escape puts the old name back.
struct RenameField: View {
    let title: String
    /// Called once, with the new name, or with nil when nothing should change.
    let finish: (String?) -> Void
    private let old: String
    @State private var text: String
    @State private var isDone = false
    @FocusState private var isFocused: Bool

    init(_ title: String, name: String, finish: @escaping (String?) -> Void) {
        self.title = title
        self.finish = finish
        old = name
        _text = State(initialValue: name)
    }

    var body: some View {
        TextField(title, text: $text)
            .textFieldStyle(.roundedBorder)
            .focused($isFocused)
            // A row that the list is just making is not in the window yet, and a request made now would be lost.
            .onAppear { Task { isFocused = true } }
            .onSubmit { end(text) }
            .onExitCommand { end(nil) }
            .onChange(of: isFocused) { before, now in if before, !now { end(text) } }
            .onDisappear { end(text) }
            .accessibilityIdentifier("macpoly.sceneTree.rename")
    }

    private func end(_ name: String?) {
        guard !isDone else { return }
        isDone = true
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        finish(name == old || name?.isEmpty != false ? nil : name)
    }
}
