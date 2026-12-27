import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyAutomation
import PolyEvaluation
import PolyExchange
import PolyMetal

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
    @State private var exportPlan: CollectionExportPlan?
    @State private var approvals = Set<ExchangeLossCode>()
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
                    }.disabled(safeMode || manifest.permissions.contains(.network)).buttonStyle(.studioPrimary)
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
                        if let exportPlan { exportReview(exportPlan.report) }
                        HStack {
                            Button("Discard") { cancel() }
                            if let exportPlan {
                                Button("Apply and export…") { export(pending, exportPlan) }.buttonStyle(.studioPrimary)
                                    .disabled(job != nil || exportPlan.report.combined.isBlocked ||
                                        !exportPlan.report.combined.requiredLossCodes.isSubset(of: approvals))
                            } else {
                                Button("Apply once") { apply(pending) }.buttonStyle(.studioPrimary)
                            }
                            if job != nil { ProgressView().controlSize(.small) }
                        }
                    } else if job != nil {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("Running isolated worker…")
                            Button("Stop") { cancel() }
                        }
                    } else {
                        Button(manifest.kind == .importer || manifest.permissions.contains(.image) ? "Choose input and run…" : "Run for review") {
                            run(package)
                        }.buttonStyle(.studioPrimary)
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
        case .meshRead: "Read the geometry, UVs and colors of selected meshes"
        case .meshEdit: "Propose new meshes and geometry changes for your review"
        case .materialRead: "Read this document's materials, and the names and sizes of its images"
        case .materialEdit: "Propose new materials, material changes and assignments for your review"
        case .modifierRead: "Read the modifier stacks of this document's objects"
        case .modifierEdit: "Propose adding, changing, applying or removing modifiers for your review"
        case .image: "Use PNG or JPEG images you choose on each run, and read their file names and sizes"
        case .export: "Ask to export this document. You choose a new folder each time"
        case .tools: "Only scripts can use MacPoly's tools"
        }
    }

    private func exportReview(_ report: CollectionExportReport) -> some View {
        let combined = report.combined
        return VStack(alignment:.leading,spacing:6) {
            Text("Files to export").font(.headline)
            ForEach(report.entries,id:\.filename) { entry in
                Text("\(entry.filename) · \(entry.members.count) objects").font(.caption.monospaced())
            }
            ForEach(combined.errors + combined.warnings,id:\.id) { issue in
                Text(issue.message).font(.caption).foregroundStyle(issue.severity == .error ? Color.red : .orange)
            }
            ForEach(combined.losses,id:\.self) { loss in Text("\(loss.code.rawValue) · \(loss.message)").font(.caption) }
            ForEach(ExchangeLossCode.allCases.filter(combined.requiredLossCodes.contains),id:\.rawValue) { code in
                Toggle("Allow \(code.rawValue) loss",isOn:Binding(get:{ approvals.contains(code) },set:{ allowed in
                    if allowed { approvals.insert(code) } else { approvals.remove(code) }
                }))
            }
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
        var images = [URL]()
        if package.manifest.permissions.contains(.image) {
            let panel = NSOpenPanel()
            panel.message = "Let \(package.manifest.title) use these images for this run only. It can read their file names and sizes."
            panel.allowedContentTypes = [.png,.jpeg]
            panel.allowsMultipleSelection = true
            guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
            images = panel.urls
        }
        error = ""
        message = ""
        job = Task {
            do {
                let result = try await host.prepare(package.id,snapshot:editor.committedSnapshot,selection:editor.selection,
                                                    controls:controls,file:file,images:images,services:.traced(),
                                                    reviewedDigest:package.digest,owner:owner)
                if !Task.isCancelled, !result.exports.isEmpty {
                    let review = Task.detached {
                        try CollectionExportPlan(snapshot:result.stagedScene,
                                                 recipe:.init(result.exports,in:result.stagedScene))
                    }
                    do {
                        let plan = try await withTaskCancellationHandler { try await review.value } onCancel: { review.cancel() }
                        if !Task.isCancelled { exportPlan = plan }
                    } catch {
                        // Release the reviewed edit so another run can start.
                        host.cancel(ifOwnedBy:owner)
                        throw error
                    }
                }
                if !Task.isCancelled { pending = result }
            } catch {
                if !Task.isCancelled {
                    self.error = [error.localizedDescription,host.diagnostic].compactMap { $0 }.joined(separator:" ")
                }
            }
            if !Task.isCancelled { job = nil; refresh() }
        }
    }

    /// Files are written beside the chosen folder first. The folder appears only
    /// together with the edits.
    private func export(_ result: ExtensionResult,_ plan: CollectionExportPlan) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ExtensionExport"
        panel.prompt = "Export"
        panel.message = "Name a new folder. Existing folders are never replaced."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        error = ""
        let work = Task.detached { [approvals] in try plan.stage(for:url,approved:approvals) }
        job = Task {
            do {
                let stage = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                if !Task.isCancelled { apply(result,publication:stage) }
            } catch {
                // Keep the review so another folder can be chosen.
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            if !Task.isCancelled { job = nil }
        }
    }

    private func apply(_ result: ExtensionResult,publication: (any ExtensionPublication)? = nil) {
        act {
            defer { pending = nil; exportPlan = nil; approvals = [] }
            try host.commit(result,snapshot:editor.committedSnapshot,selection:editor.selection,publication:publication) { plan in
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
        exportPlan = nil
        approvals = []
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
