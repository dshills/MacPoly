import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyStorage

@MainActor
struct ProjectSettingsView: View {
    let editor: DocumentEditorState
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ProjectSettings
    @State private var selected: UUID?
    @State private var checks: [ProjectLibraryCheck] = []
    @State private var packages: [String]?
    @State private var query = ""
    @State private var review: ProjectAssetReview?
    @State private var request: HistoryRequest?
    @State private var busy = false
    @State private var error = ""
    @State private var message = ""

    init(editor: DocumentEditorState) {
        self.editor = editor
        _draft = State(initialValue:editor.activeProject?.settings ?? ProjectSettings(name:"Untitled"))
        _selected = State(initialValue:editor.activeProject?.settings.libraries.first?.id)
    }

    private var project: ProjectFile? { editor.activeProject }
    private var dirty: Bool { project.map { draft != $0.settings } ?? false }
    private var selectedIndex: Int? { draft.libraries.firstIndex { $0.id == selected } }
    private var shot: URL? {
        NSDocumentController.shared.documents.compactMap { $0 as? MacPolyDocument }
            .first { $0.editorState === editor }?.fileURL
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label("Project Settings",systemImage:"folder.badge.gearshape").font(.title2.bold())
                Spacer()
                Button("New…",action:create)
                Button("Open…",action:open)
                Button("Close Project") { activate(nil) }.disabled(project == nil)
            }.disabled(dirty || busy || review != nil)
            if let project {
                settings(project).disabled(busy || review != nil)
                Divider()
                if let review {
                    confirmation(review).disabled(busy)
                } else {
                    browser(project).disabled(busy)
                }
            } else {
                ContentUnavailableView("No active project",systemImage:"folder",
                    description:Text("Create or open a local .macproject file to browse asset libraries for this shot. Opening a shot never opens a project."))
            }
            Spacer(minLength:0)
            HStack {
                if busy { ProgressView().controlSize(.small) }
                if !error.isEmpty {
                    Text(error).foregroundStyle(.red).textSelection(.enabled)
                } else {
                    Text(message).foregroundStyle(.secondary)
                }
                Spacer()
                if dirty {
                    Button("Discard Changes") { activate(project) }
                    Button("Save Project",action:save).keyboardShortcut("s")
                }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                    .disabled(dirty || review != nil)
            }.disabled(busy)
        }
        .frame(width:740,height:570,alignment:.topLeading)
        .padding(20)
        .interactiveDismissDisabled(dirty || busy || review != nil)
        .accessibilityIdentifier("macpoly.project.settings")
        .onChange(of:draft) { _,_ in clearStatus() }
        .onChange(of:selected) { _,_ in clearStatus(keepChecks:true) }
    }

    private func settings(_ project: ProjectFile) -> some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("Name")
                TextField("Project name",text:$draft.name)
                Text(project.url.lastPathComponent).foregroundStyle(.secondary)
            }
            Text("Root  \(project.root.path)").font(.callout).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle).help(project.root.path).textSelection(.enabled)
            HStack {
                Text("Asset Libraries").font(.headline)
                Spacer()
                Button("Add Folder…") { chooseFolder(project) }.disabled(draft.libraries.count >= 64)
                Button("Remove") {
                    if let index = selectedIndex {
                        draft.libraries.remove(at:index)
                        selected = draft.libraries.first?.id
                    }
                }.disabled(selectedIndex == nil)
                Button("Validate Folders") {
                    let copy = draft
                    perform({ try project.check(copy) }) { checks = $0 }
                }.disabled(draft.libraries.isEmpty)
            }
            HStack(alignment:.top,spacing:16) {
                List(draft.libraries,selection:$selected) { library in
                    HStack {
                        let check = checks.first { $0.id == library.id }
                        if !library.enabled {
                            Image(systemName:"pause.circle").accessibilityLabel("Disabled")
                        } else if let check {
                            if check.resolved == nil {
                                Image(systemName:"exclamationmark.triangle").foregroundStyle(.orange).accessibilityLabel("Unavailable")
                            } else {
                                Image(systemName:"checkmark.circle").foregroundStyle(.green).accessibilityLabel("Verified")
                            }
                        }
                        Text(library.name).lineLimit(1)
                    }.tag(library.id)
                }.frame(width:200).border(.separator)
                if let index = selectedIndex {
                    libraryFields(binding(for:draft.libraries[index]))
                } else {
                    Text("Choose a folder under the project root containing .macpoly packages.").foregroundStyle(.secondary)
                }
            }.frame(height:165)
        }
    }

    // A text field can finish editing after a list deletion. Resolve its stable
    // identity on every write so it cannot update a replacement at the old index.
    private func binding(for library: ProjectSettings.Library) -> Binding<ProjectSettings.Library> {
        Binding {
            draft.libraries.first { $0.id == library.id } ?? library
        } set: { updated in
            if let index = draft.libraries.firstIndex(where:{ $0.id == library.id }) {
                draft.libraries[index] = updated
            }
        }
    }

    private func libraryFields(_ binding: Binding<ProjectSettings.Library>) -> some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                TextField("Library name",text:binding.name)
                Toggle("Enabled",isOn:binding.enabled)
            }
            TextField("{project_root}/Assets",text:binding.folder)
                .accessibilityLabel("Library folder relative to project root")
            HStack {
                Picker("Import",selection:binding.method) {
                    ForEach(ProjectSettings.Method.allCases,id:\.self) { method in
                        Text(method.rawValue).tag(method)
                    }
                }
                Toggle("Relative links",isOn:binding.relativeLinks).disabled(binding.wrappedValue.method != .link)
            }
            if let status = checks.first(where:{ $0.id == binding.wrappedValue.id }) {
                Text(status.message).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                    .help(status.message).textSelection(.enabled)
            } else {
                Text("Use a project-relative folder. Validate to check availability.").foregroundStyle(.secondary)
            }
        }
    }

    private func browser(_ project: ProjectFile) -> some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Button("Browse Library") {
                    guard let selected else { return }
                    packages = nil
                    perform({ try project.packages(in:selected) }) { packages = $0 }
                }.disabled(dirty || selectedIndex.map { !draft.libraries[$0].enabled } ?? true)
                if packages != nil {
                    TextField("Find a package",text:$query)
                } else {
                    Text(dirty ? "Save these settings to browse." : "Browse lists direct children of one enabled folder.").foregroundStyle(.secondary)
                }
            }
            if let packages {
                let matches = packages.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
                if matches.isEmpty {
                    Text("No matching .macpoly packages.").foregroundStyle(.secondary)
                } else {
                    List(matches,id:\.self) { name in
                        HStack {
                            Text(name)
                            Spacer()
                            Button("Review…") { inspect(project,name:name) }.buttonStyle(.borderless)
                                .accessibilityLabel("Review \(name)")
                        }
                    }
                }
            }
        }
    }

    private func confirmation(_ plan: ProjectAssetReview) -> some View {
        let source = plan.item.assets
        return VStack(alignment:.leading,spacing:6) {
            Text("\(plan.library.method.rawValue) “\(source.name)” • generation \(plan.item.plan.sourceGeneration)").font(.headline)
            Text(plan.item.url.path).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            Text("\(source.objects.count) objects • \(source.materials.count) materials • \(source.skeletons.count) rigs • \(source.clips.count) clips")
            switch plan.library.method {
            case .link: Text("Link path  \(plan.reference ?? "")").textSelection(.enabled)
            case .pack: Text("Embed this library with a packed link. Existing links keep their locations.")
            case .appendReuse:
                Text("Make editable objects and reuse \(plan.item.plan.changes.reused) local dependencies. Editing shared data affects every user.")
            case .append: Text("Copy editable assets into the shot without retaining a link.")
            }
            ForEach(plan.item.plan.notes, id: \.self) { Text($0).textSelection(.enabled) }
            HStack {
                Button("Cancel Review") {
                    review = nil
                    request = nil
                    error = ""
                }
                Spacer()
                Button("Apply \(plan.library.method.rawValue)") { apply(plan) }.buttonStyle(.studioPrimary)
            }
        }
    }

    private func clearStatus(keepChecks: Bool = false) {
        if !keepChecks { checks.removeAll() }
        packages = nil
        review = nil
        request = nil
        query = ""
        error = ""
        message = ""
    }

    private func activate(_ file: ProjectFile?) {
        clearStatus()
        editor.activeProject = file
        draft = file?.settings ?? ProjectSettings(name:"Untitled")
        selected = draft.libraries.first?.id
    }

    private func create() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Untitled.macproject"
        panel.title = "Create Project in Its Root Folder"
        panel.allowedContentTypes = [UTType(filenameExtension:"macproject") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let settings = ProjectSettings(name:url.deletingPathExtension().lastPathComponent)
        perform({ try ProjectFile.create(settings,at:url) }) { activate($0) }
    }

    private func open() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension:"macproject") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform({ try ProjectFile.open(url) }) { activate($0) }
    }

    private func save() {
        guard let project else { return }
        let settings = draft
        perform({ try project.saving(settings) }) { saved in
            editor.activeProject = saved
            message = "Saved \(saved.url.lastPathComponent)"
        }
    }

    private func chooseFolder(_ project: ProjectFile) {
        let panel = NSOpenPanel()
        panel.directoryURL = project.root
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform({ try project.reference(for:url) }) { value in
            let library = ProjectSettings.Library(name:url.lastPathComponent,folder:value)
            draft.libraries.append(library)
            selected = library.id
        }
    }

    private func inspect(_ project: ProjectFile, name: String) {
        guard let selected else { return }
        let destination = editor.snapshot, location = shot, token = editor.history.request
        perform({
            try ProjectAssetReview(project:project,libraryID:selected,package:name,destination:destination,shotURL:location)
        }) { plan in
            review = plan
            request = token
        }
    }

    private func apply(_ plan: ProjectAssetReview) {
        let current = project, location = shot
        perform({ try plan.command(active:current,shotURL:location) }) { command in
            guard let request, editor.history.accepts(request), project == current, shot == location else {
                error = "The project or shot changed. Review the asset again."
                return
            }
            do {
                try editor.executeCommand(command)
                clearStatus(keepChecks:true)
                message = "Imported \(plan.item.assets.name). Undo is available in the shot."
            } catch let failure { error = failure.localizedDescription }
        }
    }

    private func perform<Value: Sendable>(_ action: @escaping @Sendable () throws -> Value,
                                           completion: @escaping @MainActor (Value) -> Void) {
        busy = true
        error = ""
        message = ""
        Task {
            defer { busy = false }
            do {
                let result = try await Task.detached(priority:.userInitiated,operation:action).value
                completion(result)
            } catch let failure { error = failure.localizedDescription }
        }
    }
}
