import AppKit
import SwiftUI

/// Return and moving focus elsewhere keep the name. Escape cancels the edit.
struct RenameField: NSViewRepresentable {
    private let title: String
    private let old: String
    private let finish: @MainActor (String?) -> Void

    init(_ title: String, name: String, finish: @escaping @MainActor (String?) -> Void) {
        self.title = title
        self.finish = finish
        old = name
    }

    func makeNSView(context: Context) -> Field {
        let field = Field(string: old)
        field.isEditable = true
        field.placeholderString = title
        field.bezelStyle = .roundedBezel
        field.font = .systemFont(ofSize: 12)
        field.usesSingleLineMode = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel(title)
        field.setAccessibilityIdentifier("macpoly.sceneTree.rename")
        field.delegate = field
        field.finish = { name in
            let name = name?.trimmingCharacters(in: .whitespacesAndNewlines)
            finish(name == old || name?.isEmpty != false ? nil : name)
        }
        return field
    }

    // The field editor owns the draft across row updates, including hover changes.
    func updateNSView(_ field: Field, context: Context) {}

    static func dismantleNSView(_ field: Field, coordinator: ()) {
        // A row can disappear before focus moves. Finish outside SwiftUI's update.
        guard let finish = field.finish else { return }
        field.finish = nil
        let name = field.currentEditor()?.string ?? field.stringValue
        DispatchQueue.main.async { finish(name) }
    }

    final class Field: NSTextField, NSTextFieldDelegate {
        var finish: (@MainActor (String?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, self.finish != nil else { return }
                self.selectText(nil)
            }
        }

        // A native viewport can take first responder without updating SwiftUI focus.
        func controlTextDidEndEditing(_ notification: Notification) {
            end(stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.cancelOperation(_:)): end(nil)
            case #selector(NSResponder.insertNewline(_:)): end(textView.string)
            default: return false
            }
            window?.makeFirstResponder(nil)
            return true
        }

        private func end(_ name: String?) {
            let action = finish
            finish = nil
            action?(name)
        }
    }
}
