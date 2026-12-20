import AppKit
import SwiftUI
import PolyCore
import PolyStorage

struct ImageLinksSheet: View {
    @Bindable var editor: DocumentEditorState
    @Environment(\.dismiss) private var dismiss
    @State private var statuses: [ImageID: String] = [:]
    @State private var error: String?
    @State private var checking = false

    var body: some View {
        let doc = editor.committedSnapshot
        let sources = (try? PackageLinks.inventory(in: doc)) ?? []
        VStack(alignment: .leading, spacing: 14) {
            Text("Image Links").font(.title2.bold())
            Text("MacPoly keeps an embedded copy of every image. Check a folder to compare linked files. Linking accepts only files that match the embedded bytes.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if doc.images.isEmpty {
                ContentUnavailableView("No images in this document", systemImage: "photo")
            } else {
                List(doc.images.keys.sorted(), id: \.self) { id in
                    let source = sources.first { $0.imageID == id }
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(doc.images[id]?.name ?? id.uuidString).bold()
                            if let source {
                                Text(source.path + " · " + (statuses[id] ?? "Unchecked")).foregroundStyle(.secondary)
                            } else {
                                Text("Embedded").foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if source != nil {
                            Button("Make Local") { edit { try PackageLinks.makeLocal(&$0, imageID: id) } }
                        }
                        Button(source == nil ? "Link…" : "Relink…") { chooseFile(id) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(checking || doc.isReadOnly)
                }
                .accessibilityIdentifier("macpoly.imageLinks.list")
            }
            if let error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Check Folder…") { check(sources) }.disabled(checking || sources.isEmpty)
                Button("Pack All") { edit { try PackageLinks.pack(&$0) } }
                    .disabled(checking || sources.isEmpty || doc.isReadOnly)
                if checking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).disabled(checking)
            }
        }
        .padding(20)
        .frame(width: 620, height: 390)
        .interactiveDismissDisabled(checking)
    }

    private func edit(_ change: (inout DocumentSnapshot) throws -> Void) {
        var doc = editor.committedSnapshot
        do {
            try change(&doc)
            try commit(doc)
        } catch { self.error = error.localizedDescription }
    }

    private func commit(_ doc: DocumentSnapshot) throws {
        guard editor.commit(try PackageLinks.command(for: doc)) else {
            throw PolyCoreError.invalidOperation("Finish the current edit and retry.")
        }
        statuses.removeAll()
        error = nil
    }

    private func chooseFile(_ id: ImageID) {
        let panel = NSOpenPanel()
        panel.prompt = "Link Matching Image"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let doc = editor.committedSnapshot
        let ticket = editor.history.request
        checking = true
        Task {
            defer { checking = false }
            do {
                let updated = try await Task.detached {
                    var copy = doc
                    try PackageLinks.relink(&copy, imageID: id, path: url.lastPathComponent,
                                            authorizedRoot: url.deletingLastPathComponent())
                    return copy
                }.value
                guard editor.history.accepts(ticket) else {
                    throw PolyCoreError.invalidOperation("The document changed. Choose the image again.")
                }
                try commit(updated)
                statuses[id] = "Available"
            } catch { self.error = error.localizedDescription }
        }
    }

    private func check(_ sources: [PackageLinks.Source]) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Check Links"
        guard panel.runModal() == .OK, let root = panel.url else { return }
        checking = true
        let doc = editor.committedSnapshot
        let ticket = editor.history.request
        Task {
            defer { checking = false }
            do {
                let values = try await Task.detached {
                    var result: [ImageID: String] = [:]
                    for source in sources {
                        switch try PackageLinks.status(of: source, in: doc, authorizedRoot: root) {
                        case .available: result[source.imageID] = "Available"
                        case .changed: result[source.imageID] = "Changed"
                        case .offline: result[source.imageID] = "Offline"
                        }
                    }
                    return result
                }.value
                guard editor.history.accepts(ticket) else { return }
                statuses = values
                error = nil
            } catch { self.error = error.localizedDescription }
        }
    }
}
