import AppKit
import SwiftUI
import PolyCore
import PolyAutomation

struct PythonConsolePane: View {
    struct Session {
        var source = "print(len(bpy.data.objects))"
        var bindings = ConsoleBindings()
        var history = ConsoleHistory()
        var transcript = ""
    }
    let editor: DocumentEditorState
    @Binding var session: Session
    let close: () -> Void
    @State private var review: ConsoleReview?
    @State private var task: Task<ConsoleReview, Error>?
    @State private var serial = 0
    @State private var failure: String?

    private static let example = """
        import bpy
        for i in range(3):
            bpy.ops.mesh.primitive_cube_add(
                location=(i * 2.5, 0, 1))
            bpy.context.object.scale = (1, 0.25, 1)
            print(bpy.context.object.name)
        print("Objects", len(bpy.data.objects))
        """

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Python subset").font(.title2.bold())
                Spacer()
                Text("Object mode · Z up · Session only").foregroundStyle(.secondary)
            }
            Text("Review a block, then run it as one undo step. Only supported bpy edits run. No files, network or external modules.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Example") { replace(Self.example) }
                Button("Selection Loop") {
                    replace("for obj in bpy.context.selected_objects:\n    obj.location.z += 1\n    print(obj.name)")
                }
                Spacer()
                Button("Previous") { replace(session.history.previous(from: session.source)) }
                    .disabled(!session.history.canRecallPrevious).keyboardShortcut("[", modifiers: .command)
                Button("Next") { replace(session.history.next(from: session.source)) }
                    .disabled(!session.history.canRecallNext).keyboardShortcut("]", modifiers: .command)
            }
            ConsoleSourceEditor(text: $session.source, help: review == nil ?
                "Return inserts a line. Command Return reviews this block." :
                "Review ready. Option Command R runs this block.")
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                .onChange(of: session.source) { _,_ in invalidate() }
            HStack {
                Text(status).font(.headline)
                Spacer()
                if task != nil {
                    ProgressView().controlSize(.small)
                    Button("Cancel Review", action: invalidate)
                }
                Button("Clear Session") { invalidate(); session = Session(source: "") }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if let failure { Text(failure).foregroundStyle(.red) }
                    else if let review {
                        if !review.output.isEmpty { Text(verbatim: review.output) }
                        if !review.edits.isEmpty { Text(verbatim: review.edits.joined(separator: "\n")) }
                        else { Text("No document edits. Run to keep any new variables.").foregroundStyle(.secondary) }
                    } else if !session.transcript.isEmpty {
                        Text(verbatim: session.transcript)
                    } else {
                        Text("Use bpy.context.object, bpy.context.selected_objects or bpy.data.objects['Cube']. Edit name, location or scale. Return inserts a line.")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
            }.frame(height: 140).accessibilityIdentifier("console.output")
            Divider()
            HStack {
                Button("Close") { invalidate(); close() }.keyboardShortcut(.cancelAction)
                Button("Undo Edit") { invalidate(); editor.performUndo() }.disabled(!editor.canUndo || task != nil)
                Button("Redo Edit") { invalidate(); editor.performRedo() }.disabled(!editor.canRedo || task != nil)
                Spacer()
                Button("Review", action: prepare)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(task != nil || session.source.isEmpty)
                    .accessibilityIdentifier("console.review")
                Button("Run", action: run)
                    .keyboardShortcut("r", modifiers: [.command, .option])
                    .buttonStyle(.studioPrimary)
                    .disabled(review == nil || editor.hasActivePreview)
                    .accessibilityIdentifier("console.run")
            }
        }
        .padding(20).frame(width: 650, height: 560)
        .onDisappear { invalidate() }
    }

    private var status: String {
        if failure != nil { return "Error" }
        if let review { return "Review · \(review.edits.count) edits" }
        if task != nil { return "Reviewing" }
        return session.transcript.isEmpty ? "Getting started" : "Recent output"
    }

    private func invalidate() {
        serial &+= 1
        task?.cancel()
        task = nil
        review = nil
        failure = nil
    }

    private func replace(_ source: String) {
        invalidate()
        session.source = source
    }

    private func prepare() {
        invalidate()
        let nonce = serial, source = session.source, bindings = session.bindings
        let snapshot = editor.committedSnapshot, selection = editor.selection
        session.history.record(source)
        let work = Task.detached {
            try PythonConsole.prepare(source, snapshot: snapshot, selection: selection, bindings: bindings,
                                      cancelled: { Task.isCancelled })
        }
        task = work
        Task {
            let result = await work.result
            guard serial == nonce else { return }
            task = nil
            do { review = try result.get() }
            catch { failure = error.localizedDescription }
        }
    }

    private func run() {
        guard let pending = review else { return }
        invalidate()
        do {
            try pending.validate(source: session.source, snapshot: editor.committedSnapshot, selection: editor.selection)
            try editor.applyAutomation(pending.automation)
            session.bindings = pending.nextBindings
            let title = pending.edits.isEmpty ? "Read only" : "Applied \(pending.edits.count) edits"
            let text = "\(title)  ›  \(pending.source.prefix(100))\n\(pending.output)\n"
            session.transcript = String((text + session.transcript).prefix(16384))
            session.source = ""
        } catch { failure = error.localizedDescription }
    }
}

/// Plain text without automatic punctuation or link handling. Return is
/// intentionally an ordinary newline. Review and Run are explicit controls.
struct ConsoleSourceEditor: NSViewRepresentable {
    @Binding var text: String
    var help = "Plain text"
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(_ text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextView else { return }
            text.wrappedValue = field.string
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let field = scroll.documentView as? NSTextView else { return scroll }
        field.isRichText = false
        field.importsGraphics = false
        field.isAutomaticLinkDetectionEnabled = false
        field.isAutomaticDataDetectionEnabled = false
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        field.isAutomaticTextReplacementEnabled = false
        field.isAutomaticSpellingCorrectionEnabled = false
        field.isContinuousSpellCheckingEnabled = false
        field.allowsUndo = true
        field.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        field.textContainerInset = NSSize(width: 6, height: 8)
        field.setAccessibilityLabel("Python subset input")
        field.setAccessibilityHelp(help)
        field.setAccessibilityIdentifier("console.source")
        field.string = text
        field.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let field = scroll.documentView as? NSTextView else { return }
        field.setAccessibilityHelp(help)
        guard field.string != text else { return }
        field.string = text
    }
}
