import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyMetal
import PolyMCP

/// Write a script, run it, and see what it did, beside the scene it changes.
struct ScriptDeskView: View {
    @Bindable var desk: ScriptDesk
    let editor: DocumentEditorState
    @Environment(\.colorScheme) private var scheme
    @State private var next: Step?

    /// What happens after the person decides about unsaved words.
    private enum Step: Equatable { case start(ScriptDesk.Language), example(URL), open }

    private var colors: StudioColors { editor.preferences.appearance.palette(scheme: scheme) }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            VStack(spacing: 10) {
                TextStudioBuffer(text: $desk.text, language: desk.language?.coloring, commands: desk.commands,
                                 help: "Command R runs this script.", label: "Script", identifier: "scripts.source", indents: true)
                    .clipShape(shape).overlay(shape.strokeBorder(.primary.opacity(0.10)))
                    .frame(minHeight: 160)
                    .layoutPriority(1)
                if let question = desk.question { ask(question) }
                if let result = desk.shownResult { report(result) }
                console
            }
            .padding([.horizontal, .bottom], 14)
        }
        .frame(minWidth: 480, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity)
        .background(colors.sidebar)
        .environment(\.studioColors, colors)
        .tint(colors.accent)
        .task { await desk.findPythons() }
        .animation(.easeOut(duration: 0.18), value: desk.question)
        .animation(.easeOut(duration: 0.18), value: desk.shownResult)
        .alert("Save your changes to \(desk.name)?", isPresented: Binding(get: { next != nil }, set: { if !$0 { next = nil } }), presenting: next) { step in
            Button("Save") { if save() { take(step) } }
            Button("Don’t Save", role: .destructive) { take(step) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("They are lost if you open another script without saving.") }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 9, style: .continuous) }

    // MARK: Parts

    private var toolbar: some View {
        HStack(spacing: 10) {
            Menu {
                Section("New") {
                    ForEach(ScriptDesk.Language.allCases, id: \.self) { language in
                        Button("\(language.title) Script") { go(.start(language)) }
                    }
                }
                Section("Examples") {
                    ForEach(ScriptDesk.examples, id: \.self) { example in
                        Button(Self.title(example)) { go(.example(example)) }
                    }
                }
                Divider()
                Button("Open…") { go(.open) }
                Button("Save As…") { _ = saveAs() }
            } label: {
                HStack(spacing: 6) {
                    Text(desk.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if desk.isEdited { Circle().fill(.secondary).frame(width: 5, height: 5).accessibilityLabel("Not saved") }
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(desk.isRunning)
            .accessibilityIdentifier("scripts.file")
            Spacer(minLength: 8)
            if desk.language == .python { pythonMenu }
            Button("Save") { save() }.keyboardShortcut("s").disabled(desk.isRunning || (desk.file != nil && !desk.isEdited))
            if desk.isRunning {
                Button("Stop", systemImage: "stop.fill") { desk.stop() }
                    .buttonStyle(.studioPrimary).keyboardShortcut(".", modifiers: .command)
                    .accessibilityIdentifier("scripts.stop")
            } else {
                Button("Run", systemImage: "play.fill") { desk.start() }
                    .buttonStyle(.studioPrimary).keyboardShortcut("r")
                    .help(desk.file == nil ? "Run this script on the open project" : "Save this script and run it on the open project")
                    .disabled(desk.question != nil || desk.text.isEmpty)
                    .accessibilityIdentifier("scripts.run")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var pythonMenu: some View {
        Menu {
            Picker("Python", selection: Binding(get: { desk.python }, set: { desk.choose($0) })) {
                Text(desk.pythons?.first.map { "Automatic, \($0.title)" } ?? "Automatic").tag(InstalledPython?.none)
                ForEach(others) { Text($0.title).tag(Optional($0)) }
            }
            .pickerStyle(.inline).labelsHidden()
            Divider()
            Button("Other…") { pickPython() }
        } label: {
            Text((desk.python ?? desk.pythons?.first).map { "Python \($0.version)" } ?? (desk.pythons == nil ? "Python" : "No Python found"))
                .font(.system(size: 12)).lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(desk.isRunning)
        .help("The Python that runs your scripts")
        .accessibilityLabel("Python")
        .accessibilityIdentifier("scripts.python")
    }

    /// Every one that was found, and the chosen one when it is somewhere else.
    private var others: [InstalledPython] {
        let found = desk.pythons ?? []
        return found + (desk.python.map { found.contains($0) ? [] : [$0] } ?? [])
    }

    private func pickPython() {
        let panel = NSOpenPanel()
        panel.message = "Choose a Python program, such as bin/python3 in a virtual environment."
        panel.showsHiddenFiles = true
        // A virtual environment's Python is a link, and it only works by its own name.
        panel.resolvesAliases = false
        if let program = choose(panel) { Task { await desk.choosePython(at: program) } }
    }

    private func ask(_ question: ScriptDesk.Question) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "hand.raised.fill").foregroundStyle(colors.accent).font(.system(size: 15)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                switch question {
                case .trust:
                    Text("Do you trust \(desk.name)?").font(.system(size: 13, weight: .semibold))
                    StudioHint("A script is a full program. It can read and change files on this Mac, not only this project. Run it if you know where it comes from.")
                case .permissions(let permissions):
                    Text("\(desk.name) wants to work on this project").font(.system(size: 13, weight: .semibold))
                    StudioHint(Self.sentence(permissions))
                case .folder(let folder):
                    Text("\(desk.name) wants to use files in “\(folder.lastPathComponent)”").font(.system(size: 13, weight: .semibold))
                    StudioHint("Its tools can read files in \((folder.path as NSString).abbreviatingWithTildeInPath), write new ones and replace old ones. Undo does not bring files back.")
                }
                HStack {
                    Button(question == .trust ? "Run Script" : "Allow") { desk.answer(true) }
                        .buttonStyle(.studioPrimary).accessibilityIdentifier("scripts.allow")
                    Button(question == .trust ? "Cancel" : "Don’t Allow") { desk.answer(false) }.keyboardShortcut(.cancelAction)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(colors.field, in: shape)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("scripts.question")
    }

    private func report(_ result: ScriptDesk.Result) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            switch result {
            case .changed(let text, _):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                Text(text)
                Spacer(minLength: 8)
                if desk.canUndoResult { Button("Undo") { desk.undoResult() } }
            case .unchanged(let text):
                Image(systemName: "circle.dashed").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(text)
                Spacer(minLength: 8)
            case .failed(let text, let line):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                Text(text)
                Spacer(minLength: 8)
                if let line { Button("Show Line \(line)") { desk.commands.reveal(line) } }
            }
        }
        .font(.system(size: 12.5))
        .fixedSize(horizontal: false, vertical: true)
        .controlSize(.small)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("scripts.result")
    }

    private var console: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                StudioCaption("Output")
                if desk.isRunning { ProgressView().controlSize(.mini) }
                Spacer()
                if !desk.output.isEmpty { Button("Clear") { desk.clearOutput() }.buttonStyle(.borderless).controlSize(.small) }
            }
            ScrollView {
                Group {
                    if desk.output.isEmpty { Text("What the script prints shows here.").foregroundStyle(.secondary) } else { Text(printed) }
                }
                .font(.system(size: 11.5, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.top, for: .alignment)
            .background(colors.field, in: shape)
            .accessibilityIdentifier("scripts.output")
        }
        .frame(minHeight: 90, idealHeight: 130, maxHeight: 180)
    }

    private var printed: AttributedString {
        desk.output.reduce(into: AttributedString()) { all, piece in
            var part = AttributedString(piece.text)
            if piece.isError { part.foregroundColor = colors.isLight ? Color(red: 0.70, green: 0.12, blue: 0.10) : Color(red: 1, green: 0.58, blue: 0.54) }
            all += part
        }
    }

    // MARK: Files

    private func go(_ step: Step) { if desk.isEdited { next = step } else { take(step) } }

    private func take(_ step: Step) {
        switch step {
        case .start(let language): desk.start(language)
        case .example(let file): desk.openExample(file)
        case .open:
            let panel = NSOpenPanel()
            panel.allowedContentTypes = Self.types
            panel.message = "Choose a Python, TypeScript, Go, Rust, C++ or C script."
            if let file = choose(panel) { desk.open(file) }
        }
    }

    @discardableResult private func save() -> Bool { desk.file == nil ? saveAs() : desk.save() }

    private func saveAs() -> Bool {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = desk.name
        panel.allowedContentTypes = desk.language.flatMap { UTType(filenameExtension: $0.rawValue) }.map { [$0] } ?? Self.types
        guard let file = choose(panel) else { return false }
        return desk.save(to: file)
    }

    /// The project's window becomes active after a file panel, so this gives the keys back to the script.
    private func choose(_ panel: NSSavePanel) -> URL? {
        defer {
            let window = NSApp.windows.first { ($0 as? ScriptWindow)?.desk === desk }
            Task { window?.makeKeyAndOrderFront(nil) }
        }
        return panel.runModal() == .OK ? panel.url : nil
    }

    private static let types = ScriptDesk.Language.allCases.compactMap { UTType(filenameExtension: $0.rawValue) }

    // MARK: Words

    static func title(_ example: URL) -> String {
        let name = example.deletingPathExtension().lastPathComponent.capitalized
        return ScriptDesk.Language(file: example.lastPathComponent).map { "\(name) in \($0.title)" } ?? name
    }

    /// "It can look at objects and shapes, and change objects, shapes and materials."
    static func sentence(_ permissions: [ExtensionPermission]) -> String {
        let names: [(String, ExtensionPermission, ExtensionPermission)] = [
            ("objects", .read, .edit), ("shapes", .meshRead, .meshEdit), ("materials", .materialRead, .materialEdit), ("modifiers", .modifierRead, .modifierEdit)]
        let edits = names.filter { permissions.contains($0.2) }.map(\.0)
        let reads = names.filter { permissions.contains($0.1) && !permissions.contains($0.2) }.map(\.0)
        func list(_ words: [String]) -> String {
            words.count < 2 ? words.joined() : words.dropLast().joined(separator: ", ") + " and " + words[words.count - 1]
        }
        if permissions.contains(.tools) {
            return "It asks to use all of MacPoly’s tools, so it can change anything in this project. You can undo everything it does in one step. It asks again before a tool uses files."
        }
        let parts = [reads.isEmpty ? nil : "look at \(list(reads))", edits.isEmpty ? nil : "add, change and remove \(list(edits))"].compactMap { $0 }
        return "It asks to \(parts.joined(separator: ", and to ")). You can undo everything it does in one step."
    }
}

/// The Scripts window. It stays above its project, and the project stays the main window.
final class ScriptWindow: NSPanel {
    let desk: ScriptDesk

    init(editor: DocumentEditorState) {
        desk = ScriptDesk(editor: editor, defaults: UserPreferences.shared.defaults, services: .traced(), tools: { MCPScriptTools(folder: $0) })
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 640), styleMask: [.titled, .closable, .resizable],
                   backing: .buffered, defer: false)
        title = "Scripts"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.fullScreenAuxiliary]
        contentViewController = NSHostingController(rootView: ScriptDeskView(desk: desk, editor: editor))
        contentMinSize = ScriptDesk.smallest
        setContentSize(NSSize(width: 560, height: 640))
    }

    private var opened: (at: ScriptDesk.Place, saved: ScriptDesk.Place?)?

    /// Opens at the lower left, or where the person left it.
    func place(over project: NSWindow, sidebar: Double, inspector: Double) {
        let saved = desk.place
        setFrame(ScriptDesk.frame(saved, size: frame.size, project: project.frame, sidebar: sidebar, inspector: inspector,
                                   screens: NSScreen.screens.map(\.visibleFrame)), display: false)
        opened = (offset(from: project), saved)
        for name in [NSWindow.didMoveNotification, NSWindow.didEndLiveResizeNotification] {
            NotificationCenter.default.removeObserver(self, name: name, object: self)
            NotificationCenter.default.addObserver(self, selector: #selector(moved), name: name, object: self)
        }
    }

    private func offset(from project: NSWindow) -> ScriptDesk.Place {
        .init(x: frame.maxX - project.frame.maxX, y: frame.maxY - project.frame.maxY, width: frame.width, height: frame.height)
    }

    /// Remembers a place that the person chose. This window also moves along with its project, which changes nothing.
    @objc private func moved() {
        // The project's own frame may still be the old one now.
        DispatchQueue.main.async { [weak self] in
            guard let self, let opened, let project = parent else { return }
            let now = offset(from: project)
            desk.place = now == opened.at ? opened.saved : now
        }
    }

    /// Undo in the text is about the text, not the scene.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let field = firstResponder as? NSTextView, event.charactersIgnoringModifiers?.lowercased() == "z",
           case let keys = event.modifierFlags.intersection([.command, .shift, .option, .control]), keys == .command || keys == [.command, .shift] {
            if keys == .command { field.undoManager?.undo() } else { field.undoManager?.redo() }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func close() {
        desk.stop()
        desk.keep()
        parent?.removeChildWindow(self)
        super.close()
    }
}

extension StudioWindowController {
    @objc func scriptsAction(_ sender: Any?) {
        guard let window else { return }
        let panel = scriptWindow ?? ScriptWindow(editor: macPolyDocument.editorState)
        scriptWindow = panel
        if panel.parent == nil {
            let editor = macPolyDocument.editorState
            let shows = !editor.viewportOnly
            panel.place(over: window, sidebar: shows && editor.showLeftSidebar ? editor.preferences.leftSidebarWidth : 0,
                        inspector: shows && editor.showInspector ? editor.preferences.inspectorWidth : 0)
            window.addChildWindow(panel, ordered: .above)
        }
        panel.makeKeyAndOrderFront(nil)
    }
}
