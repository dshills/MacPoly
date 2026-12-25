import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyExchange

/// Reads files of any kind, shows a picture of each, says in plain words what comes in and what does not,
/// and then adds everything with one button.
struct SceneImportView: View {
    /// What the window was opened for. It takes every kind of file either way.
    enum Family: String {
        case any = "", fbx = "FBX", usd = "USD", glb = "GLB", obj = "OBJ"

        var extensions: [String] {
            switch self {
            case .any: SceneImportPlan.extensions
            case .fbx: ["fbx"]
            case .usd: ["usdz", "usda", "usdc", "usd"]
            case .glb: ["glb", "gltf"]
            case .obj: ["obj"]
            }
        }
    }

    let editor: DocumentEditorState
    let family: Family
    let dismiss: () -> Void
    @State private var session: SceneImportSession
    @State private var showsOptions = false
    @State private var failure: String?
    @State private var finishing: Task<Void, Never>?
    @State private var isTarget = false
    /// The list takes the room it needs, up to a limit, so that no line is cut in half without need.
    @State private var reviewHeight = 0.0
    private static let tallestReview = 380.0
    @Environment(\.studioColors) private var colors

    init(editor: DocumentEditorState, family: Family, files: [URL], session: SceneImportSession? = nil, dismiss: @escaping () -> Void) {
        self.editor = editor
        self.family = family
        self.dismiss = dismiss
        _session = State(initialValue: session ?? SceneImportSession(files, projectRate: editor.activeClip?.fps, scene: editor.committedSnapshot))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                    Text("Bring in models, characters and animation from other programs.").font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                if !session.items.isEmpty { chooseButton("Add Files…") }
            }
            if session.items.isEmpty { start } else {
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        SceneImportPicture(strip: session.current.flatMap { session.pictures.strips[$0.url] }, isReading: session.current?.isReading == true)
                        if session.items.count > 1 { fileList }
                    }
                    .frame(width: 312)
                    review.frame(maxWidth: .infinity, minHeight: 214, alignment: .topLeading)
                }
                .frame(height: min(max(session.items.count > 1 ? 330 : 236, reviewHeight), Self.tallestReview), alignment: .top)
                options
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.octagon.fill").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("macpoly.exchange.importFailure")
            }
            footer
        }
        .font(.system(size: 12.5))
        .overlay { if isTarget { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(colors.accent, lineWidth: 2).padding(-8).allowsHitTesting(false) } }
        .dropDestination(for: URL.self) { files, _ in take(files) } isTargeted: { isTarget = $0 }
        .onAppear { session.start() }
        .onDisappear {
            finishing?.cancel()
            session.stop()
        }
    }

    private var title: String {
        switch session.items.count {
        case 0: "Import"
        case 1: "Import “\(session.items[0].url.lastPathComponent)”"
        case let count: "Import \(count) Files"
        }
    }

    // MARK: - Before a file is chosen

    private var start: some View {
        VStack(spacing: 10) {
            Image(systemName: "square.and.arrow.down").font(.system(size: 30, weight: .light)).foregroundStyle(colors.accent)
            Text("Drop files here, or choose them").font(.system(size: 14, weight: .semibold))
            StudioHint("FBX, USD, Alembic, glTF, OBJ, STL and PLY. You see everything before it is added.")
            chooseButton("Choose Files…").controlSize(.large).padding(.top, 2)
        }
        .frame(maxWidth: .infinity, minHeight: 236)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04))
            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
        }
    }

    private func chooseButton(_ title: String) -> some View {
        Button(title, action: chooseFiles).accessibilityIdentifier("macpoly.exchange.chooseFile")
    }

    // MARK: - Files

    private var fileList: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(session.items) { item in
                    HStack(spacing: 8) {
                        Group {
                            if item.isReading || item.isComparing { ProgressView().controlSize(.mini) } else {
                                Image(systemName: item.failure == nil ? "checkmark.circle.fill" : "exclamationmark.octagon.fill").foregroundStyle(item.failure == nil ? Color.green : .red)
                            }
                        }
                        .frame(width: 16)
                        Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        Button { session.remove(item.url) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                            .help("Leave this file out").accessibilityLabel("Leave out \(item.url.lastPathComponent)")
                    }
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(item.id == session.current?.id ? colors.accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture { session.shown = item.url }
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(item.id == session.current?.id ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { session.shown = item.url }
                }
            }
        }
        .accessibilityIdentifier("macpoly.exchange.importFiles")
    }

    // MARK: - What is in the file

    @ViewBuilder
    private var review: some View {
        if let item = session.current {
            switch item.state {
            case .reading:
                VStack(alignment: .leading, spacing: 6) {
                    Text("Reading \(item.url.lastPathComponent)…").foregroundStyle(.secondary).accessibilityIdentifier("macpoly.exchange.importProgress")
                    if item.takesLong { StudioHint(size(of: item.url).map { "It is \($0) large, so this takes a moment. You can cancel at any time." } ?? "This takes a moment. You can cancel at any time.") }
                }
            case .failed(let text):
                VStack(alignment: .leading, spacing: 10) {
                    Label("This file cannot be opened", systemImage: "exclamationmark.octagon.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(.red)
                    Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).accessibilityIdentifier("macpoly.exchange.importFailure")
                    if SceneImportSummary.asksForFolder(text) { folderButton }
                }
            case .ready(let result, let summary):
                ScrollView {
                    VStack(alignment: .leading, spacing: 7) {
                        if session.settings.addsToScene {
                            if let earlier = item.earlier { earlierImport(earlier, of: item) } else if item.isComparing, item.takesLong {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small).frame(width: 18)
                                    Text("Comparing it with your scene…").foregroundStyle(.secondary)
                                }
                                .padding(.bottom, 5).accessibilityElement(children: .combine).accessibilityIdentifier("macpoly.exchange.comparing")
                            }
                        }
                        StudioCaption(item.replaces && session.settings.addsToScene ? "In the File" : "Comes In")
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(summary.contents, id: \.text) { line($0.symbol, $0.text, colors.accent) }
                            if let size = summary.size { line("ruler", size, .secondary) }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("macpoly.exchange.importContents")
                        ForEach(result.variants) { variant in versions(variant, in: item, among: result.variants) }
                        StudioCaption("Changes or Stays Behind").padding(.top, 5)
                        if summary.changes.isEmpty { line("checkmark.circle", "Nothing. Everything comes in as it is.", .green) } else {
                            VStack(alignment: .leading, spacing: 7) { ForEach(summary.changes, id: \.self) { line("exclamationmark.triangle", $0, .orange) } }
                                .accessibilityElement(children: .contain)
                                .accessibilityIdentifier("macpoly.exchange.importOmissions")
                            if summary.wantsFolder { folderButton }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: Double.self) { $0.size.height } action: { reviewHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private func size(of file: URL) -> String? {
        (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map { Int64($0).formatted(.byteCount(style: .file)) }
    }

    // MARK: - An earlier import of the same file

    private func earlierImport(_ earlier: ImportReplacement, of item: SceneImportSession.Item) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            StudioCaption(earlier.isSameFile ? "Already in Your Scene" : "Looks Like Something in Your Scene")
            Picker("Earlier import", selection: Binding(get: { item.replaces }, set: { session.setReplaces($0, in: item.url) })) {
                Text("Replace It").tag(true)
                Text("Add Another Copy").tag(false)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("Replacing takes the new shapes. Names, places, materials, modifiers, collision and your own motion stay as they are in your scene.")
            .accessibilityIdentifier("macpoly.exchange.earlierImport")
            if item.replaces {
                VStack(alignment: .leading, spacing: 7) { ForEach(earlier.lines.filter { item.choice.addsNew || $0.symbol != "plus.circle" }, id: \.text) { line($0.symbol, $0.text, colors.accent) } }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("macpoly.exchange.earlierChanges")
                if let question = earlier.question {
                    line("hand.raised", question + " Which version stays?", .orange)
                    Picker("Which version stays", selection: Binding(get: { item.choice.edited }, set: { value in change(item) { $0.edited = value } })) {
                        if item.choice.edited == .ask { Text("Choose…").tag(ImportReplacement.Edited.ask) }
                        Text("Mine").tag(ImportReplacement.Edited.keep)
                        Text("The one from the file").tag(ImportReplacement.Edited.replace)
                    }
                    .labelsHidden().fixedSize().padding(.leading, 26)
                    .accessibilityIdentifier("macpoly.exchange.editedHere")
                }
                if !earlier.added.isEmpty || earlier.figures.contains(where: { !$0.newMoves.isEmpty }) {
                    Toggle("Add what is new in the file", isOn: Binding(get: { item.choice.addsNew }, set: { value in change(item) { $0.addsNew = value } }))
                        .padding(.leading, 26).accessibilityIdentifier("macpoly.exchange.addNew")
                }
            }
        }
        .padding(.bottom, 5)
    }

    private func change(_ item: SceneImportSession.Item, _ edit: (inout SceneImportReplace) -> Void) {
        var choice = item.choice
        edit(&choice)
        session.setChoice(choice, in: item.url)
    }

    private func line(_ symbol: String, _ text: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color).frame(width: 18).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Two parts can have a choice of the same name, so then the part is named as well.
    private func versions(_ variant: SceneVariant, in item: SceneImportSession.Item, among all: [SceneVariant]) -> some View {
        let name = variant.name.prefix(1).uppercased() + variant.name.dropFirst()
        return Picker(all.count { $0.name == variant.name } > 1 ? "\(name) of \(variant.part)" : name, selection: Binding(
            get: { variant.selected ?? "" }, set: { session.choose($0, for: variant, in: item.url) })) {
            if variant.selected == nil { Text("None").tag("") }
            ForEach(variant.options, id: \.self) { Text($0).tag($0) }
        }
        .frame(maxWidth: 260, alignment: .leading)
        .help("This part of the file comes in several versions.")
        .accessibilityIdentifier("macpoly.exchange.version.\(variant.id)")
    }

    private var folderButton: some View {
        Button("Choose the Folder…", action: chooseFolder).accessibilityIdentifier("macpoly.exchange.chooseFolder")
    }

    // MARK: - Options

    private func setting<Value>(_ path: WritableKeyPath<SceneImportSettings, Value>) -> Binding<Value> {
        Binding(get: { session.settings[keyPath: path] }, set: { value in session.change { $0[keyPath: path] = value } })
    }

    private var options: some View {
        DisclosureGroup("Options", isExpanded: $showsOptions) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 9) {
                GridRow {
                    Text("Animation")
                    Toggle("Leave out bones, shape keys and all motion", isOn: setting(\.staticOnly)).accessibilityIdentifier("macpoly.exchange.staticOnly")
                }
                GridRow {
                    Text("Linked files")
                    HStack {
                        Text(session.folder?.lastPathComponent ?? "No folder chosen").foregroundStyle(session.folder == nil ? .secondary : .primary).lineLimit(1).truncationMode(.middle)
                        Button("Choose Folder…", action: chooseFolder).help("Pictures and layers that a file links to are read from this folder only.")
                        if session.folder != nil { Button("Clear") { session.use(nil) } }
                    }
                }
                if session.has("abc") {
                    GridRow {
                        Text("Alembic")
                        Picker("One unit is", selection: setting(\.alembicUnit)) { units }.fixedSize()
                            .help("Alembic files do not say how large they are. Change this when the size looks wrong.")
                            .accessibilityIdentifier("macpoly.exchange.alembicUnit")
                    }
                }
                if session.has("obj") {
                    GridRow {
                        Text("OBJ")
                        HStack {
                            Picker("One unit is", selection: setting(\.obj.sourceUnit)) { units }.fixedSize()
                            Picker("Up is", selection: setting(\.obj.upAxis)) { ForEach(Axis3D.allCases, id: \.self) { Text($0.rawValue.uppercased()).tag($0) } }.fixedSize()
                            Toggle("Flip pictures", isOn: setting(\.obj.flipV)).help("Most files need this. Turn it off when pictures are upside down.")
                        }
                    }
                }
                if session.has("glb", "gltf") {
                    GridRow {
                        Text("glTF")
                        HStack {
                            Picker("Frames a second", selection: setting(\.framesPerSecond)) {
                                Text("As in the file").tag(Int?.none)
                                ForEach([24, 25, 30, 50, 60], id: \.self) { Text("\($0)").tag(Int?.some($0)) }
                            }
                            .fixedSize().help("The speed stays the same. This only sets how many frames the timeline shows.")
                            .accessibilityIdentifier("macpoly.exchange.framesPerSecond")
                            Toggle("Show files that are only partly supported", isOn: setting(\.allowsPartialPreview)).help("They open in their own window, to look at only.")
                        }
                    }
                }
            }
            .padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("macpoly.exchange.options")
    }

    private var units: some View { ForEach(LengthUnit.allCases, id: \.self) { Text($0 == .meters ? "a metre" : $0 == .centimeters ? "a centimetre" : "a millimetre").tag($0) } }

    // MARK: - Finish

    /// Copies to look at only cannot join a scene.
    private var adds: Bool { session.settings.addsToScene && !session.results.contains(where: \.isPartialPreview) }

    private var footer: some View {
        HStack(spacing: 10) {
            Picker("Put it in", selection: setting(\.addsToScene)) {
                Text("This scene").tag(true)
                Text("A new window").tag(false)
            }
            .pickerStyle(.segmented).fixedSize()
            .help("Your choice is remembered.")
            .accessibilityIdentifier("macpoly.exchange.addToScene")
            Spacer()
            if finishing != nil { ProgressView().controlSize(.small).accessibilityLabel("Importing") }
            // While a file is read, the window says so already.
            if let blocked, !session.items.isEmpty, !session.isReading {
                Text(blocked).font(.system(size: 11.5)).foregroundStyle(.secondary).multilineTextAlignment(.trailing).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("macpoly.exchange.blocked")
            }
            Button("Cancel") {
                finishing?.cancel()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            Button(action, action: finish)
                .buttonStyle(.studioPrimary).keyboardShortcut(.defaultAction)
                .disabled(blocked != nil || finishing != nil)
                .help(blocked ?? (adds ? "Adds everything in one step that you can undo." : "Your open scene does not change."))
                .accessibilityIdentifier("macpoly.exchange.confirmImport" + family.rawValue)
        }
    }

    private var action: String {
        let ready = session.results.count, all = session.items.count
        let what = !session.isReading && ready > 0 && ready < all ? " \(ready) of \(all)" : ""
        if adds, ready > 0, session.items.allSatisfy({ $0.result == nil || $0.replaces }) { return "Replace\(what) in Scene" }
        return adds ? "Add\(what) to Scene" : "Open\(what) in New Window"
    }

    /// Why the main button cannot be used yet.
    private var blocked: String? {
        if session.items.isEmpty { return "Choose a file first." }
        if session.isReading { return session.items.contains(where: \.isReading) ? "Files are still being read." : "MacPoly is still comparing the file with your scene." }
        if adds, let open = session.items.first(where: \.isUndecided) { return open.earlier?.request ?? "Choose which version stays in “\(open.url.lastPathComponent)”." }
        return session.results.isEmpty ? "None of these files can be opened." : nil
    }

    // MARK: - Work

    @discardableResult
    private func take(_ files: [URL]) -> Bool {
        let usable = files.filter { SceneImportPlan.extensions.contains($0.pathExtension.lowercased()) }
        failure = usable.count == files.count ? nil : "“\(files.first { !usable.contains($0) }?.lastPathComponent ?? "")” is not a kind of file that this window opens."
        session.add(usable)
        return !usable.isEmpty
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = family.extensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        panel.prompt = "Look Inside"
        if panel.runModal() == .OK { take(panel.urls) }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = session.current?.url.deletingLastPathComponent()
        panel.prompt = "Use This Folder"
        panel.message = "Pictures and layers that the file links to are read from this folder only."
        if panel.runModal() == .OK, let url = panel.url { session.use(url) }
    }

    private func finish() {
        let results = session.results, files = session.items.filter { $0.result != nil }.map(\.url)
        guard !results.isEmpty, finishing == nil else { return }
        failure = nil
        let replacing = session.items.filter { $0.result != nil }.map { $0.replaces ? $0.choice : nil }
        let requested = editor.history.request, destination = editor.committedSnapshot, adds = adds
        finishing = Task {
            defer { finishing = nil }
            let worker = Task.detached(priority: .userInitiated) {
                (plan: try adds ? SceneImportPlan.add(results, to: destination, replacing: replacing) : nil, scene: try adds ? nil : SceneImportPlan.scene(results))
            }
            do {
                let (plan, scene) = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                try Task.checkCancellation()
                _ = try editor.finishImport(results, plan: plan, scene: scene, requested: requested, files: files, dismiss: dismiss)
            } catch {
                if !Task.isCancelled { failure = ExchangeError.plainText(error) }
            }
        }
    }
}
