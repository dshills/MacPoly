import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyAutomation
import PolyStorage

/// One isolated buffer per sheet. Applying the buffer to the document and
/// applying a reviewed automation plan are separate, undoable actions.
@MainActor
struct TextStudioView: View {
    let editor: DocumentEditorState
    let close: () -> Void
    @State private var original: TextBlock?
    @State private var draft: TextBlock
    @State private var file: ExternalTextFile?
    @State private var commands = TextStudioCommands()
    @State private var line = ""
    @State private var review: ConsoleReview?
    @State private var token: HistoryRequest?
    @State private var worker: Task<ConsoleReview,Error>?
    @State private var serial = 0
    @State private var reading = false
    @State private var failure = ""
    @State private var message = ""
    @State private var confirmDelete = false
    @State private var confirmSave = false

    init(editor: DocumentEditorState, close: @escaping () -> Void) {
        self.editor = editor
        self.close = close
        let first = editor.committedSnapshot.textBlocks.first
        _original = State(initialValue:first)
        _draft = State(initialValue:first ?? TextBlock(name:"Untitled"))
    }

    private var blocks: [TextBlock] { editor.committedSnapshot.textBlocks }
    private var edited: Bool {
        if let original { return draft != original }
        return draft.name != "Untitled" || draft.language != .plain || !draft.body.isEmpty || file != nil
    }
    private var python: Bool { draft.language == .python }
    private var busy: Bool { reading || worker != nil }

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            heading.disabled(busy)
            HStack(spacing:14) {
                sidebar.disabled(edited || busy)
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        TextField("Text name",text:$draft.name).accessibilityIdentifier("textStudio.name")
                        Picker("Syntax",selection:$draft.language) {
                            Text("Plain text").tag(TextBlock.Language.plain)
                            Text("Python").tag(TextBlock.Language.python)
                        }.frame(width:178)
                    }
                    TextStudioBuffer(text:$draft.body,language:python ? .python : nil,commands:commands,help:sourceHelp)
                        .id(draft.id)
                        .border(.separator)
                        .frame(minHeight:250)
                    tools
                }.disabled(reading)
            }
            Divider()
            if let review { confirmation(review) }
            footer
        }
        .frame(width:810,height:600)
        .padding(18)
        .accessibilityIdentifier("textStudio.editor")
        .onChange(of:draft) { _,_ in invalidate() }
        .onDisappear { worker?.cancel() }
        .alert("Delete this text from the document?",isPresented:$confirmDelete) {
            Button("Delete",role:.destructive) { commit(removing:true) }
            Button("Cancel",role:.cancel) {}
        }
        .alert("Replace the opened file with this buffer?",isPresented:$confirmSave) {
            Button("Replace",role:.destructive) {
                guard let file else { return }
                let body = draft.body
                access({ try file.saving(body) }) { saved($0) }
            }
            Button("Cancel",role:.cancel) {}
        } message: {
            Text("This writes a new UTF-8 file with owner-only read and write permissions. File metadata and executable bits are not retained.\n\(file?.url.path ?? "")")
        }
    }

    private var heading: some View {
        HStack {
            Label("Text Editor",systemImage:"doc.text").font(.title2.bold())
            Spacer()
            Button("Open File…",action:open).disabled(edited)
            Button("Save Copy…",action:saveCopy)
            if let file {
                Button("Save File…") { confirmSave = true }
                    .help(file.url.path)
                    .disabled(file.body.utf8.elementsEqual(draft.body.utf8))
            }
            Divider().frame(height:20)
            Button("Discard",action:reload).disabled(!edited)
            Button("Apply to Document") { commit(removing:false) }
                .disabled(original != nil && !edited)
                .keyboardShortcut("s")
                .accessibilityIdentifier("textStudio.apply")
        }
    }

    private var sidebar: some View {
        VStack(alignment:.leading,spacing:8) {
            Text("Document Texts").font(.headline)
            HStack {
                Button("New") { show(nil) }
                Button("Example") {
                    show(nil)
                    draft.name = unique("Example.py")
                    draft.language = .python
                    draft.body = "import bpy\nbpy.ops.mesh.primitive_cube_add(location=(1, 2, 3))\nprint(len(bpy.data.objects))\n"
                }
            }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:3) {
                    ForEach(blocks) { block in
                        Button { show(block) } label: {
                            Label(block.name,systemImage:block.language == .python ? "chevron.left.forwardslash.chevron.right" : "doc.plaintext")
                                .lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                                .padding(6)
                                .background(block.id == original?.id ? Color.accentColor.opacity(0.2) : .clear,
                                            in:RoundedRectangle(cornerRadius:5))
                        }.buttonStyle(.plain).help(block.name)
                    }
                }
            }
            HStack {
                Button("Duplicate") {
                    let copy = draft
                    show(nil)
                    draft.name = unique(copy.name)
                    draft.language = copy.language
                    draft.body = copy.body
                }
                Button("Delete…",role:.destructive) { confirmDelete = true }
            }.disabled(original == nil)
        }.frame(width:176)
    }

    private var tools: some View {
        HStack {
            Button("Find") { commands.find(replace:false) }.keyboardShortcut("f")
            Button("Replace") { commands.find(replace:true) }.keyboardShortcut("f",modifiers:[.command,.option])
            Button("Undo") { commands.field?.undoManager?.undo() }.keyboardShortcut("z")
            Button("Redo") { commands.field?.undoManager?.redo() }.keyboardShortcut("z",modifiers:[.command,.shift])
            Spacer()
            TextField("Line",text:$line).frame(width:62).onSubmit { commands.reveal(Int(line) ?? 0) }
            Button("Go") { commands.reveal(Int(line) ?? 0) }
            Text("\(draft.body.utf8.count) B").monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func confirmation(_ plan: ConsoleReview) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text("Proposed changes • \(plan.edits.count)").font(.headline)
            ScrollView {
                Text(verbatim:([plan.output] + plan.edits).filter { !$0.isEmpty }.joined(separator:"\n"))
                    .font(.system(.callout,design:.monospaced)).textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }.frame(height:84)
            HStack {
                Button("Cancel Review") { invalidate() }
                Spacer()
                Button("Run Reviewed Script") { run(plan) }
                    .buttonStyle(.studioPrimary)
                    .disabled(editor.hasActivePreview || reading)
                    .keyboardShortcut("r",modifiers:[.option,.command])
                    .accessibilityIdentifier("textStudio.run")
            }
        }
    }

    private var footer: some View {
        HStack(spacing:10) {
            if busy { ProgressView().controlSize(.small) }
            if worker != nil {
                Button("Cancel Review") { invalidate() }
            } else if python && review == nil {
                Button("Review Script",action:prepare)
                    .disabled(reading || editor.hasActivePreview || draft.body.isEmpty)
                    .keyboardShortcut(.return,modifiers:.command)
                    .accessibilityIdentifier("textStudio.review")
            }
            if !failure.isEmpty {
                Text(verbatim:failure).foregroundStyle(.red).textSelection(.enabled)
            } else {
                Text(message.isEmpty ? hint : message).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Done",action:close).disabled(edited || busy).keyboardShortcut(.cancelAction)
        }
    }

    private var sourceHelp: String {
        if !failure.isEmpty { return failure }
        if let review { return "Review ready, \(review.edits.count) proposed edits. Option Command R applies them." }
        return python ? "Command Return reviews this buffer without applying it." : "Plain text"
    }

    private var hint: String {
        if edited { return "Local buffer. Apply to keep in this document or discard before switching." }
        if python { return "Only the bounded console subset runs after review. Scripts never run on load." }
        return "Choose a text, open a UTF-8 file or start typing."
    }

    private func unique(_ name: String) -> String {
        var base = name.trimmingCharacters(in:.whitespacesAndNewlines)
        if base.isEmpty { base = "Untitled" }
        while base.utf8.count > 150 { base.removeLast() }
        var result = base, suffix = 1
        while blocks.contains(where:{ $0.name == result }) {
            result = "\(base).\(suffix)"
            suffix += 1
        }
        return result
    }

    private func show(_ block: TextBlock?) {
        invalidate()
        file = nil
        original = block
        draft = block ?? TextBlock(name:"Untitled")
        line = ""
    }

    private func reload() {
        show(blocks.first { $0.id == original?.id } ?? blocks.first)
    }

    private func commit(removing: Bool) {
        invalidate()
        do {
            let command = try TextBlock.edit(original,to:removing ? nil : draft,in:editor.committedSnapshot)
            try editor.executeCommand(command)
            if removing { show(blocks.first) }
            else { original = draft }
            message = removing ? "Removed text block." : "Applied to document. Save the shot to write its package."
        } catch { failure = error.localizedDescription }
    }

    private func open() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["py","txt","md"].compactMap { UTType(filenameExtension:$0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        access({ try ExternalTextFile.read(url) }) { opened in
            show(nil)
            draft.name = unique(opened.url.lastPathComponent)
            draft.language = opened.url.pathExtension.lowercased() == "py" ? .python : .plain
            draft.body = opened.body
            file = opened
        }
    }

    private func saveCopy() {
        let panel = NSSavePanel()
        // A block name may come from an untrusted document. Never use it
        // to select a filesystem location or construct a path.
        panel.nameFieldStringValue = python ? "Script.py" : "Text.txt"
        panel.allowedContentTypes = ["py","txt","md"].compactMap { UTType(filenameExtension:$0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let body = draft.body
        access({ try ExternalTextFile.create(body,at:url) }) { saved($0) }
    }

    private func saved(_ result: ExternalTextFile) {
        file = result
        message = "Saved \(result.url.lastPathComponent). Use Apply to update document text."
    }

    private func access(_ operation: @escaping @Sendable () throws -> ExternalTextFile,
                        completion: @escaping @MainActor (ExternalTextFile) -> Void) {
        invalidate()
        reading = true
        Task {
            defer { reading = false }
            do {
                let result = try await Task.detached(priority:.userInitiated,operation:operation).value
                completion(result)
            } catch { failure = error.localizedDescription }
        }
    }

    private func invalidate() {
        worker?.cancel()
        worker = nil
        review = nil
        token = nil
        serial += 1
        failure = ""
        message = ""
    }

    private func prepare() {
        invalidate()
        let nonce = serial, input = draft, snapshot = editor.committedSnapshot, selection = editor.selection
        token = editor.history.request
        let work = Task.detached {
            try PythonConsole.prepare(input.body,snapshot:snapshot,selection:selection,cancelled:{ Task.isCancelled })
        }
        worker = work
        Task {
            let outcome = await work.result
            guard nonce == serial else { return }
            worker = nil
            guard draft == input else { return }
            do { review = try outcome.get() }
            catch let error as PythonConsoleError {
                failure = error.localizedDescription
                line = String(error.line)
                commands.reveal(error.line)
            } catch { failure = error.localizedDescription }
        }
    }

    private func run(_ plan: ConsoleReview) {
        let request = token
        invalidate()
        do {
            guard python, let request, editor.history.accepts(request) else {
                throw AutomationError("The document changed. Review this script again.")
            }
            try plan.validate(source:draft.body,snapshot:editor.committedSnapshot,selection:editor.selection)
            try editor.applyAutomation(plan.automation)
            message = plan.edits.isEmpty ? "Read only. No scene edits." : "Applied \(plan.edits.count) edits in one undo group."
        } catch { failure = error.localizedDescription }
    }
}
