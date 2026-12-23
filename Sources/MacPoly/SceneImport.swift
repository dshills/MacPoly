import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyExchange

// MARK: - One way in for each format

/// The menu, a dropped file and anything else that opens a file for the current scene all start here.
/// With no file the user chooses one.
extension DocumentEditorState {
    func beginImportGLB(from file: URL? = nil) { presentImport?(.importGLB, file) }
    func beginImportOBJ(from file: URL? = nil) { presentImport?(.importOBJ, file) }
    func beginImportFBX(from file: URL? = nil) { presentImport?(.importFBX, file) }
    func beginImportUSD(from file: URL? = nil) { presentImport?(.importUSD, file) }

    /// Adds the mesh of an STL file, which counts in millimetres, in one undo step.
    func importSTL(from file: URL) throws {
        let imported = try STLExchange.importSTL(from: file, unitScale: 0.001)
        let name = makeUniqueName(imported.objectName)
        let object = SceneObject(name: name, collectionID: snapshot.rootCollectionID,
                                 kind: .mesh(MeshObjectData(meshID: imported.mesh.meshID, materialSlots: [nil])))
        if commit(.addObject(object: object, mesh: imported.mesh, meshName: "\(name)Mesh")) {
            statusBannerMessage = "Imported STL '\(file.lastPathComponent)' (\(imported.triangleCount) tris, watertight: \(imported.isWatertight ? "Yes" : "No"))"
        }
    }

    /// Adds a finished import in one undo step, or opens it in its own window when there is no command.
    /// Returns false when the scene refused it, which the scene explains itself.
    func finishImport(_ result: ExchangeImportResult, command: DocumentCommand?, requested: HistoryRequest, file: URL, dismiss: () -> Void) throws -> Bool {
        let target: DocumentEditorState
        if let command {
            guard history.accepts(requested), !hasActivePreview else {
                throw ExchangeError.invalidInput("The destination changed. Review the current scene and import again.")
            }
            guard commit(command) else { return false }
            target = self
            dismiss()
        } else {
            guard let controller = NSDocumentController.shared as? MacPolyDocumentController else {
                throw ExchangeError.invalidInput("Cannot open a separate document.")
            }
            let document = MacPolyDocument(imported: result.snapshot)
            target = document.editorState
            dismiss()
            controller.addDocument(document)
            controller.presentDocument(document, forceNewWindow: true)
        }
        let status = result.isPartialPreview ? "Read-only partial preview" : "Imported"
        let warning = result.report.warnings.first.map { " · " + $0.message } ?? ""
        target.statusBannerMessage = status + " " + file.lastPathComponent + warning
        target.frameVisibleScene()
        return true
    }
}

// MARK: - Review

/// Reads an FBX or USD file, says what is in it and what cannot come along, and then adds or opens it.
struct SceneImportView: View {
    enum Family {
        case fbx, usd

        var extensions: [String] { self == .fbx ? ["fbx"] : ["usdz", "usda", "usdc", "usd"] }
        var title: String { self == .fbx ? "Import FBX" : "Import USD" }
        var detail: String { self == .fbx ? "Bring in models, materials, skeletons and animation." : "Bring in models, materials, cameras and lights." }
        var identifier: String { self == .fbx ? "FBX" : "USD" }
    }

    /// Everything that changes what the file reads as.
    struct Request: Equatable {
        var file: URL?
        var folder: URL?
        var staticOnly = false
    }

    let editor: DocumentEditorState
    let family: Family
    let dismiss: () -> Void
    @State private var request: Request
    @State private var addsToScene = false
    @State private var result: ExchangeImportResult?
    @State private var failure: String?
    @State private var reading = false
    @State private var finishing: Task<Void, Never>?

    init(editor: DocumentEditorState, family: Family, file: URL?, dismiss: @escaping () -> Void) {
        self.editor = editor
        self.family = family
        self.dismiss = dismiss
        _request = State(initialValue: Request(file: file))
    }

    private var isArchive: Bool { request.file?.pathExtension.lowercased() == "usdz" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(family.title).font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(family.detail).font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            .padding(.bottom, 2)

            row("File", request.file?.lastPathComponent ?? "No file chosen", isSet: request.file != nil) {
                Button("Choose File…", action: chooseFile)
                    .accessibilityIdentifier("macpoly.exchange.chooseFile")
            }
            row("Linked files", isArchive ? "Inside the file" : request.folder?.lastPathComponent ?? "No folder chosen", isSet: isArchive || request.folder != nil) {
                if request.folder != nil, !isArchive {
                    Button("Clear") { request.folder = nil }.help("Stop reading files from this folder")
                }
                Button("Choose Folder…", action: chooseFolder)
                    .disabled(isArchive)
                    .help(isArchive ? "A USDZ file holds its own files, so it needs no folder." : "Files that the scene links to are read from this folder only.")
                    .accessibilityIdentifier("macpoly.exchange.chooseFolder")
            }
            if family == .fbx {
                Toggle("Leave out skeletons, shape keys and animation", isOn: $request.staticOnly)
                    .help("Brings in the shapes as they stand at rest.")
                    .accessibilityIdentifier("macpoly.exchange.staticOnly")
            }
            Toggle("Add to the scene that is open", isOn: $addsToScene)
                .help("Otherwise the file opens in a new window.")
                .accessibilityIdentifier("macpoly.exchange.addToScene")

            review

            HStack {
                Button("Cancel") {
                    finishing?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                if finishing != nil { ProgressView().controlSize(.small).accessibilityLabel("Importing") }
                Button(addsToScene ? "Add to Scene" : "Open in New Window", action: finish)
                    .buttonStyle(.studioPrimary)
                    .disabled(result == nil || finishing != nil)
                    .help(blocked ?? (addsToScene ? "Adds everything in one step that you can undo." : "Your open scene does not change."))
                    .accessibilityIdentifier("macpoly.exchange.confirmImport" + family.identifier)
            }
        }
        .task(id: request) { await read() }
        .onDisappear { finishing?.cancel() }
    }

    /// Why the main button cannot be used yet.
    private var blocked: String? {
        if request.file == nil { return "Choose a file first." }
        if reading { return "The file is still being read." }
        return result == nil ? "This file cannot be imported." : nil
    }

    private func row(_ title: String, _ value: String, isSet: Bool, @ViewBuilder controls: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(title).frame(width: 96, alignment: .leading)
            Text(value).foregroundStyle(isSet ? .primary : .secondary).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            controls()
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var review: some View {
        VStack(alignment: .leading, spacing: 6) {
            if reading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading \(request.file?.lastPathComponent ?? "the file")…").foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("macpoly.exchange.importProgress")
            } else if let failure {
                Label(failure, systemImage: "exclamationmark.octagon.fill")
                    .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .accessibilityIdentifier("macpoly.exchange.importFailure")
            } else if let result {
                StudioCaption("What Comes In")
                Text(Self.contents(result)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("macpoly.exchange.importContents")
                StudioCaption("What Changes").padding(.top, 4)
                if result.report.warnings.isEmpty {
                    Text("Nothing is left out.").foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(result.report.warnings, id: \.id) { item in
                                Label(item.message, systemImage: "exclamationmark.triangle")
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityIdentifier("macpoly.exchange.importOmissions")
                }
            } else {
                StudioHint("Choose a file to see what is in it.")
            }
        }
        .font(.system(size: 12))
        // The window keeps the size it opens with, so the review has its room from the start.
        .frame(maxWidth: .infinity, minHeight: 190, maxHeight: 190, alignment: .topLeading)
    }

    /// The contents as numbers with words, and the size.
    static func contents(_ result: ExchangeImportResult) -> String {
        let scene = result.snapshot
        let counts = [(scene.objects.count, "object"), (scene.meshes.count, "mesh"), (scene.materials.count, "material"), (scene.images.count, "image"),
                      (scene.skeletons.count, "skeleton"), (scene.clips.count, "clip")]
        let parts = counts.filter { $0.0 > 0 }.map { count, word in "\(count) " + (count == 1 ? word : word == "mesh" ? "meshes" : word + "s") }
        guard result.bounds.isValid else { return parts.joined(separator: ", ") }
        let size = result.bounds.extents
        return parts.joined(separator: ", ") + String(format: "\n%.2f m wide, %.2f m high, %.2f m deep", size.x, size.y, size.z)
    }

    // MARK: - Work

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = family.extensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { request.file = url }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = request.file?.deletingLastPathComponent()
        panel.prompt = "Use This Folder"
        panel.message = "Images and layers that the file links to are read from this folder only."
        if panel.runModal() == .OK, let url = panel.url { request.folder = url }
    }

    nonisolated static func load(_ request: Request) throws -> ExchangeImportResult? {
        guard let file = request.file else { return nil }
        guard let format = ExchangeFormat(rawValue: file.pathExtension.lowercased()) else { throw ExchangeError.invalidInput("This kind of file cannot be imported.") }
        let result = try ExchangeRegistry.read(format, from: file, authorizedRoot: request.folder, options: .init(staticOnly: request.staticOnly))
        try Task.checkCancellation()
        return result
    }

    private func read() async {
        result = nil
        failure = nil
        guard request.file != nil else { return }
        reading = true
        let request = request
        let worker = Task.detached(priority: .userInitiated) { try Self.load(request) }
        let outcome = await withTaskCancellationHandler(operation: { await worker.result }, onCancel: { worker.cancel() })
        // A newer request has its own reader, which now owns the progress.
        guard !Task.isCancelled else { return }
        reading = false
        switch outcome {
        case .success(let value): result = value
        case .failure(let error): failure = error.localizedDescription
        }
    }

    private func finish() {
        guard let result, let file = request.file, finishing == nil else { return }
        failure = nil
        let requested = editor.history.request, destination = editor.committedSnapshot, append = addsToScene
        finishing = Task {
            defer { finishing = nil }
            let worker = Task.detached(priority: .userInitiated) { try append ? result.appendCommand(to: destination) : nil }
            do {
                let command = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                try Task.checkCancellation()
                _ = try editor.finishImport(result, command: command, requested: requested, file: file, dismiss: dismiss)
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }
}
