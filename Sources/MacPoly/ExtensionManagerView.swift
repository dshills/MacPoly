import AppKit
import SwiftUI
import PolyCore

@MainActor
struct ExtensionManagerView: View {
    let editor: DocumentEditorState
    private let host = ExtensionHost.shared
    let dismiss: () -> Void
    @State private var packages = [ExtensionReview]()
    @State private var events = [ExtensionEvent]()
    @State private var selected: String?
    @State private var installing: ExtensionReview?
    @State private var controls = [String:Double]()
    @State private var pending: ExtensionResult?
    @State private var owner = UUID()
    @State private var job: Task<Void,Never>?
    @State private var safeMode = false
    @State private var error = ""
    @State private var message = ""

    init(editor: DocumentEditorState, dismiss: @escaping () -> Void) {
        self.editor = editor
        self.dismiss = dismiss
    }

    private var focus: ExtensionReview? {
        installing ?? packages.first { $0.id == selected }
    }

    private var busy: Bool { job != nil || pending != nil }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label("Extensions",systemImage:"puzzlepiece.extension").font(.title2.weight(.semibold))
                Spacer()
                Toggle("Safe mode",isOn:Binding(get:{ safeMode },set:{ enabled in
                    cancel()
                    act { try host.setSafeMode(enabled) }
                })).toggleStyle(.switch).disabled(host.forcedSafeMode)
                Button("Done") { cancel(); dismiss() }.keyboardShortcut(.cancelAction)
            }
            if safeMode {
                Label("All extensions are blocked. Leaving safe mode requires new document grants.",
                      systemImage:"lock.shield").foregroundStyle(.orange)
            }
            if !error.isEmpty { Label(error,systemImage:"exclamationmark.triangle").foregroundStyle(.orange) }
            else if !message.isEmpty { Label(message,systemImage:"checkmark.circle").foregroundStyle(.secondary) }
            HSplitView {
                VStack(alignment:.leading) {
                    List(packages,selection:$selected) { package in
                        VStack(alignment:.leading,spacing:3) {
                            Text(package.manifest.title).fontWeight(.medium)
                            Text(package.manifest.kind.rawValue.capitalized).font(.caption).foregroundStyle(.secondary)
                        }.tag(package.id)
                    }
                    .disabled(busy || installing != nil)
                    Button("Review package…",systemImage:"plus") { review() }
                        .disabled(busy || safeMode || installing != nil)
                }.frame(minWidth:165,idealWidth:180,maxWidth:260).padding(.trailing,10)
                ScrollView {
                    if let focus {
                        details(focus).padding(.horizontal,12)
                    } else {
                        ContentUnavailableView("Review a local .mpx file",systemImage:"puzzlepiece",
                            description:Text("Installation stores the reviewed script. Only a separate document grant enables it."))
                    }
                }.frame(minWidth:420)
            }.frame(minHeight:320)
            Divider()
            DisclosureGroup("Activity · last \(events.count) events") {
                ScrollView {
                    LazyVStack(spacing:4) {
                        ForEach(events) { event in
                            HStack {
                                Text(event.time,style:.time).foregroundStyle(.secondary)
                                Text(event.extensionID)
                                Spacer()
                                Text(event.status).monospaced()
                            }.font(.caption)
                        }
                    }
                }.frame(height:94)
            }
        }
        .padding(18).frame(minWidth:720,idealWidth:760,minHeight:500,idealHeight:580)
        .onAppear { refresh(); selected = packages.first?.id }
        .onDisappear { cancel() }
        .onChange(of:selected) { controls = [:] }
    }

    private func details(_ package: ExtensionReview) -> some View {
        let manifest = package.manifest
        let id = package.id
        let authorized = host.authorized(id,for:editor.snapshot.documentID)
        return VStack(alignment:.leading,spacing:12) {
            Text(manifest.title).font(.title3.bold())
            Text(id).font(.caption.monospaced()).textSelection(.enabled)
            Text("API \(manifest.version) · \(manifest.kind.rawValue) · \(manifest.timeoutMS) ms · 192 MiB resident limit")
                .foregroundStyle(.secondary)
            ForEach(manifest.permissions,id:\.self) { permission in
                Label(permissionDescription(permission),systemImage:"key.horizontal")
            }
            DisclosureGroup("View worker script and SHA-256") {
                Text(package.digest).font(.caption.monospaced()).textSelection(.enabled)
                Text(manifest.script).font(.caption.monospaced()).textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }
            Divider()
            if installing != nil {
                Text("Only install code you trust. This copy starts disabled.").foregroundStyle(.secondary)
                HStack {
                    Button("Cancel") { installing = nil; error = "" }
                    Button("Install disabled") {
                        act {
                            try host.install(package)
                            installing = nil
                            selected = id
                            message = "Installed. Review permissions before enabling this document."
                        }
                    }.disabled(safeMode || manifest.permissions.contains(.network)).buttonStyle(.borderedProminent)
                }
            } else {
                if authorized {
                    Label("Enabled for \(editor.snapshot.name)",systemImage:"lock.open")
                    ForEach(manifest.controls) { field in
                        let value = Binding(get:{ controls[field.id] ?? field.initial },set:{ controls[field.id] = $0 })
                        HStack {
                            Text(field.title)
                            Slider(value:value,in:field.minimum...field.maximum)
                            Text(value.wrappedValue,format:.number.precision(.fractionLength(2)))
                                .monospacedDigit().frame(minWidth:56)
                        }.disabled(busy)
                    }
                    if let pending {
                        Text("Review \(pending.operations.count) operations").font(.headline)
                        Text(pending.operations.prefix(12).joined(separator:", ") + (pending.operations.count > 12 ? "…" : ""))
                            .font(.caption.monospaced())
                        DisclosureGroup("Inspect proposed commands") {
                            LazyVStack(alignment:.leading) {
                                ForEach(pending.proposedChanges.indices,id:\.self) { index in
                                    Text(pending.proposedChanges[index]).font(.caption.monospaced()).textSelection(.enabled)
                                }
                            }
                        }
                        HStack {
                            Button("Discard") { cancel() }
                            Button("Apply once") { apply(pending) }.buttonStyle(.borderedProminent)
                        }
                    } else if job != nil {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("Running isolated worker…")
                            Button("Stop") { cancel() }
                        }
                    } else {
                        Button(manifest.kind == .importer ? "Choose input and run…" : "Run for review") {
                            run(package)
                        }.buttonStyle(.borderedProminent)
                    }
                } else {
                    Button("Grant for \(editor.snapshot.name)") {
                        act { try host.grant(id,documentID:editor.snapshot.documentID,permissions:Set(manifest.permissions),
                                            reviewedDigest:package.digest) }
                    }.disabled(safeMode)
                    Text("A grant applies to this document for the current app session. Files require a separate choice on every run.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Disable") { cancel(); act { host.disable(id) } }.disabled(!authorized)
                    Button("Revoke grants") { cancel(); act { host.revoke(id) } }
                    Spacer()
                    Button("Remove",role:.destructive) {
                        act { try host.remove(id); selected = nil }
                    }.disabled(busy)
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private func permissionDescription(_ permission: ExtensionPermission) -> String {
        switch permission {
        case .read: "Read object names, IDs, positions, scale and selection"
        case .edit: "Propose edits to this document for your review"
        case .file: "Read one selected text file, up to 1 MiB"
        case .network: "Network access is blocked in API v1"
        }
    }

    private func review() {
        let panel = NSOpenPanel()
        panel.message = "Select a local extension manifest (.mpx)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        act { installing = try ExtensionReview(url:url) }
    }

    private func run(_ package: ExtensionReview) {
        var file: URL?
        if package.manifest.kind == .importer {
            let panel = NSOpenPanel()
            panel.message = "Share this file's text with \(package.manifest.title) for this run only."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            file = url
        }
        error = ""
        message = ""
        job = Task {
            do {
                let result = try await host.prepare(package.id,snapshot:editor.snapshot,selection:editor.selection,
                                                    controls:controls,file:file,reviewedDigest:package.digest,owner:owner)
                if !Task.isCancelled { pending = result }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            if !Task.isCancelled { job = nil; refresh() }
        }
    }

    private func apply(_ result: ExtensionResult) {
        act {
            defer { pending = nil }
            try host.commit(result,snapshot:editor.snapshot,selection:editor.selection) { plan in
                guard !editor.hasActivePreview else { throw ExtensionFailure.stale }
                if let command = plan.command { try editor.executeCommand(command) }
                else { editor.updateSelection { $0 = plan.selection } }
            }
            message = "Applied \(result.operations.count) operations."
        }
    }

    private func cancel() {
        if busy { host.cancel(ifOwnedBy:owner) }
        job?.cancel()
        job = nil
        pending = nil
        refresh()
    }

    private func refresh() {
        packages = host.installed
        events = host.events
        safeMode = host.safeMode
    }

    private func act(_ work: () throws -> Void) {
        error = ""
        message = ""
        do { try work() } catch { self.error = error.localizedDescription }
        refresh()
    }
}
