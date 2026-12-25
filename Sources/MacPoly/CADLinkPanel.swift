import AppKit
import Observation
import PolyCore
import SwiftUI
import UniformTypeIdentifiers

extension MacPolyDocumentController {
    /// Keep a starter scene or an unrelated model intact, including its undo stack.
    @objc func openCADLink(_ sender: Any?) {
        let current = currentDocument as? MacPolyDocument
        if let owner = current?.windowControllers.first as? StudioWindowController {
            if let desk = owner.cadLinkWindow { desk.showWindow(nil); return }
            if owner.state.snapshot.cadLink != nil {
                owner.cadLinkWindow = CADLinkWindow(owner: owner)
                return
            }
        }
        guard !CADLinkDesk.opening, let url = CADLinkDesk.pickSource() else { return }
        // Read first: a file that isn't a snapshot must not leave an empty window behind.
        CADLinkDesk.opening = true
        Task {
            defer { CADLinkDesk.opening = false }
            do {
                showCADLink(try await Task.detached(priority: .userInitiated) { try CADLinkDesk.File(url) }.value)
            } catch {
                let alert = NSAlert()
                alert.messageText = "This file can’t be linked"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    private func showCADLink(_ file: CADLinkDesk.File) {
        let current = currentDocument as? MacPolyDocument
        let doc: MacPolyDocument
        if let current, current.editorState.committedSnapshot.objects.isEmpty,
           !current.editorState.committedSnapshot.isReadOnly, !current.editorState.hasActivePreview {
            doc = current
        } else {
            doc = MacPolyDocument(template: .emptyScene)
            addDocument(doc)
            presentDocument(doc, forceNewWindow: true)
        }
        guard let owner = doc.windowControllers.first as? StudioWindowController else { return }
        let window = CADLinkWindow(owner: owner)
        owner.cadLinkWindow = window
        window.desk.load(file.url, opened: file)
    }
}

@MainActor
final class CADLinkWindow: NSWindowController, NSWindowDelegate {
    let desk: CADLinkDesk
    private weak var documentOwner: StudioWindowController?

    init(owner: StudioWindowController) {
        self.documentOwner = owner
        desk = CADLinkDesk(editor: owner.state)
        desk.openPreview = { [weak owner] in owner?.quickRenderPreview(nil) }
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .resizable, .utilityWindow],
                            backing: .buffered, defer: false)
        super.init(window: panel)
        panel.title = "MacCad Live Link"
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.fullScreenAuxiliary]
        panel.contentViewController = NSHostingController(rootView: CADLinkPanel(desk: desk))
        panel.contentMinSize = NSSize(width: 340, height: 360)
        panel.setContentSize(NSSize(width: 370, height: 610))
        panel.delegate = self
        if let host = owner.window {
            panel.setFrameTopLeftPoint(NSPoint(x: host.frame.maxX - 386, y: host.frame.maxY - 74))
            host.addChildWindow(panel, ordered: .above)
        }
        if !UserPreferences.shared.isIsolated { panel.setFrameAutosaveName("MacPolyCADLink") }
        showWindow(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func windowWillClose(_ notification: Notification) {
        desk.close()
        if let window { window.parent?.removeChildWindow(window) }
        documentOwner?.cadLinkWindow = nil
    }
}

@MainActor @Observable
final class CADLinkDesk {
    let editor: DocumentEditorState
    private(set) var source: URL?
    private(set) var busy = false
    var watching = false
    var message = ""
    var failed = false
    var selected: UUID?
    private var loading: Task<Void, Never>?
    var openPreview: (() -> Void)?

    func studio(_ view: CADStudioView) {
        guard ready, !previewing else { return }
        let base = editor.committedSnapshot
        let token = editor.history.request
        busy = true
        report("Setting up the studio…")
        loading = Task {
            defer { busy = false; loading = nil }
            do {
                let command = try await Task.detached(priority: .userInitiated) {
                    try base.cadStudioCommand(view: view)
                }.value
                guard !Task.isCancelled, editor.history.accepts(token), !editor.hasActivePreview, !editor.isPlaying else {
                    report("The scene changed. Set up the studio again.")
                    return
                }
                guard editor.commit(command) else {
                    report("Studio setup failed. Check the document for details.", failure: true)
                    return
                }
                report("Studio ready. Undo removes the setup.")
                openPreview?()
            } catch { report(error.localizedDescription, failure: true) }
        }
    }

    // Check file identity as well as time to detect atomic replacements. The
    // URL comes only from an open panel and is never followed from a document.
    struct Stamp: Equatable, Sendable {
        let date: Date?
        let size: Int?
        let inode: UInt64?
        init(_ url: URL) throws {
            let info = try FileManager.default.attributesOfItem(atPath: url.path)
            guard info[.type] as? FileAttributeType == .typeRegular else {
                throw PolyCoreError.invalidOperation("Choose a regular .cadlink file.")
            }
            date = info[.modificationDate] as? Date
            size = info[.size] as? Int
            inode = info[.systemFileNumber] as? UInt64
        }
    }
    private var accepted: Stamp?

    /// A snapshot that has been read, with the state of its file at that moment.
    struct File: Sendable {
        let url: URL, link: CADLink, stamp: Stamp
        init(_ url: URL) throws {
            stamp = try Stamp(url)
            link = try CADLink.read(from: url)
            self.url = url
            guard stamp == (try Stamp(url)) else {
                throw PolyCoreError.invalidOperation("The file changed while it was being read. Try again.")
            }
        }
    }
    /// True while the first snapshot of a document is being read.
    static var opening = false

    init(editor: DocumentEditorState) { self.editor = editor }

    private let previewLabel = "MacCad Live Link"
    var previewing: Bool { editor.history.previewSession?.label == previewLabel }
    var hasExistingLights: Bool {
        let scene = editor.snapshot
        return scene.objects.contains { id, object in
            (object.kind.lightData?.intensity ?? 0) > 0 && scene.effectiveRenderVisible(objectID: id)
        }
    }

    var ready: Bool {
        !busy && (!editor.hasActivePreview || previewing) && !editor.isPlaying && editor.selection.mode == .object &&
            !editor.snapshot.isReadOnly && editor.agent?.personMayEdit != false
    }

    func close() {
        cancelPreview()
        watching = false
        loading?.cancel()
        loading = nil
    }

    static func pickSource() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose a MacCad snapshot"
        panel.prompt = "Link"
        panel.allowedContentTypes = [UTType(filenameExtension: "cadlink") ?? .data]
        return panel.runModal() == .OK ? panel.url : nil
    }

    func report(_ text: String, failure: Bool = false) {
        message = text
        failed = failure
    }

    func load(_ url: URL, automatic: Bool = false, opened: File? = nil) {
        guard ready, !previewing else { return }
        let base = editor.committedSnapshot
        let token = editor.history.request
        busy = true
        report("Reading \(url.lastPathComponent)…")
        loading = Task {
            defer { busy = false; loading = nil }
            do {
                let (command, stamp) = try await Task.detached(priority: .userInitiated) { () throws -> (DocumentCommand?, Stamp) in
                    let file = try opened ?? File(url)
                    let latest = file.link
                    if let old = base.cadLink, old.linkID == latest.linkID, old.revision == latest.revision {
                        guard old == latest else {
                            throw PolyCoreError.invalidOperation("The file changed without a new revision. Export a new snapshot in MacCad.")
                        }
                        return (nil, file.stamp)
                    }
                    return (try base.cadLinkCommand(latest), file.stamp)
                }.value
                guard !Task.isCancelled, !automatic || watching else { return }
                guard editor.history.accepts(token), !editor.hasActivePreview, !editor.isPlaying else {
                    report("The scene changed. Refresh when ready.")
                    return
                }
                if let command {
                    guard editor.commit(command) else {
                        watching = false
                        report("Link not applied. Check the document for details.", failure: true)
                        return
                    }
                    if base.cadLink == nil {
                        editor.shadingMode = .materialPreview
                        editor.frameVisibleScene()
                    }
                }
                source = url
                accepted = stamp
                report(command == nil ? "Already up to date." : "Loaded \(url.lastPathComponent).")
            } catch {
                watching = false
                report(error.localizedDescription, failure: true)
            }
        }
    }

    func checkSource() async {
        guard watching, ready, !previewing, let source, let accepted, editor.committedSnapshot.cadLink != nil else { return }
        do {
            let stamp = try await Task.detached(priority: .utility) { try Stamp(source) }.value
            guard !Task.isCancelled, watching, self.source == source, accepted != stamp else { return }
            load(source, automatic: true)
        } catch {
            watching = false
            report(error.localizedDescription, failure: true)
        }
    }

    // Resolve every slider change against the same committed document.
    // Only Apply records history. An external preview belongs to its own tool.
    func preview(_ command: () throws -> DocumentCommand) {
        guard ready else { return }
        do {
            let update = try command()
            if !previewing { try editor.history.beginPreview(label: previewLabel).get() }
            _ = try editor.history.updatePreview(command: update).get()
            editor.previewCADChange()
            report("")
        } catch {
            cancelPreview()
            report(error.localizedDescription, failure: true)
        }
    }

    func cancelPreview() {
        guard previewing else { return }
        editor.history.cancelPreview()
        editor.reevaluateScene()
    }

    func commit(_ command: () throws -> DocumentCommand, success: String) {
        guard ready else { return }
        cancelPreview()
        do {
            guard editor.commit(try command()) else {
                report("Edit not applied. Check the document for details.", failure: true)
                return
            }
            report(success)
        } catch { report(error.localizedDescription, failure: true) }
    }

    func saveReturn() {
        guard ready, !previewing else { return }
        busy = true
        defer { busy = false }
        do {
            let panel = NSSavePanel()
            panel.title = "Return changes for MacCad review"
            panel.nameFieldStringValue = (source?.deletingPathExtension().lastPathComponent ?? "Review") + ".cadreturn"
            panel.allowedContentTypes = [UTType(filenameExtension: "cadreturn") ?? .data]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try writeReturn(to: url)
            report("Saved \(url.lastPathComponent) for review.")
        } catch { report(error.localizedDescription, failure: true) }
    }

    func writeReturn(to url: URL) throws {
        guard url.isFileURL, url.pathExtension.lowercased() == "cadreturn",
              url.resolvingSymlinksInPath() != source?.resolvingSymlinksInPath() else {
            throw PolyCoreError.invalidOperation("Choose a separate .cadreturn file.")
        }
        try editor.committedSnapshot.cadReturnData().write(to: url, options: .atomic)
    }
}

private struct CADLinkPanel: View {
    @Bindable var desk: CADLinkDesk
    @Environment(\.colorScheme) private var scheme
    @State private var draft = FinishDraft()
    @State private var baseline = FinishDraft()
    @State private var offset = [Double](repeating: 0, count: 4)
    @State private var originalOffset = [Double](repeating: 0, count: 4)
    @State private var shaped = false
    private let corners = ["Lower left", "Lower right", "Upper left", "Upper right"]

    private var editor: DocumentEditorState { desk.editor }
    private var colors: StudioColors { editor.preferences.appearance.palette(scheme: scheme) }
    private var dirty: Bool { draft != baseline || offset != originalOffset }

    var body: some View {
        VStack(spacing: 0) {
            if let link = editor.snapshot.cadLink {
                let part = link.parts.first(where: { $0.id == desk.selected }) ?? link.parts.first
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        sourceCard(link)
                        if let part {
                            partPicker(link, part)
                            finishCard(part)
                            sculptCard(part)
                        }
                    }
                    .padding(14)
                }
                .onChange(of: part?.id, initial: true) { _, _ in restore(part) }
                .onChange(of: editor.committedSnapshot.revision) { _, _ in restore(part) }
                .onChange(of: desk.previewing) { _, active in
                    if !active { restore(part) }
                }
                .onChange(of: draft) { _, _ in
                    guard let part, offset == originalOffset else { return }
                    if draft == baseline { desk.cancelPreview() }
                    else { desk.preview { try editor.committedSnapshot.cadFinishCommand(id: part.id, finish: draft.finish) } }
                }
                .onChange(of: offset) { _, _ in
                    guard let part, draft == baseline else { return }
                    if offset == originalOffset { desk.cancelPreview() }
                    else { desk.preview { try shapeCommand(part) } }
                }
                .onChange(of: editor.selection.activeObjectID) { _, object in
                    if !dirty, let part = link.parts.first(where: { $0.objectID == object }) { desk.selected = part.id }
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    status
                    Button { desk.saveReturn() } label: {
                        Label("Save Return for Review…", systemImage: "arrowshape.turn.up.left")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!desk.ready || dirty)
                    .accessibilityIdentifier("macpoly.cadlink.return")
                    .help("Write finish and sculpt changes for review in MacCad. The CAD source stays untouched.")
                }
                .padding(14)
            } else {
                ContentUnavailableView {
                    Label("Link a MacCad assembly", systemImage: "link")
                } description: {
                    Text("Choose a .cadlink snapshot to bring parts, finishes and movement into this scene.")
                } actions: {
                    if desk.busy { ProgressView().controlSize(.small) }
                    else { chooseButton.buttonStyle(.borderedProminent) }
                }
                status.padding(14)
            }
        }
        .frame(minWidth: 340, minHeight: 360)
        .background(colors.window)
        .tint(colors.accent)
        .task(id: desk.watching) {
            while desk.watching && !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                if !dirty { await desk.checkSource() }
            }
        }
    }

    @ViewBuilder private var status: some View {
        if desk.busy { ProgressView(desk.message).controlSize(.small) }
        else if !desk.ready {
            Text("Pause playback and finish edits in Object mode.").font(.callout).foregroundStyle(.secondary)
        } else {
            if desk.failed {
                Label(desk.message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if dirty {
                HStack {
                    Text(desk.previewing ? "Previewing changes" : "Apply edits before refreshing.").font(.callout)
                    Spacer()
                    Button("Reset") { desk.cancelPreview(); draft = baseline; resetShape(); desk.report("") }
                }
            } else if !desk.failed, !desk.message.isEmpty {
                Text(desk.message).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var chooseButton: some View {
        Button(desk.source == nil ? "Choose Snapshot…" : "Change File…") {
            if let file = CADLinkDesk.pickSource() { desk.load(file) }
        }
        .disabled(!desk.ready || dirty)
    }

    private func sourceCard(_ link: CADLink) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(desk.source?.lastPathComponent ?? "Saved assembly", systemImage: "link")
                .font(.headline).lineLimit(1).truncationMode(.middle)
                .help(desk.source?.path ?? "Choose the matching .cadlink file to reconnect.")
            Text("\(link.parts.count) parts  ·  Revision \(link.revision.uuidString.prefix(8))")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                chooseButton
                if let source = desk.source {
                    Button("Refresh", systemImage: "arrow.clockwise") { desk.load(source) }
                        .disabled(!desk.ready || dirty)
                        .accessibilityIdentifier("macpoly.cadlink.refresh")
                }
            }
            if desk.source != nil {
                Toggle("Watch for new revisions", isOn: $desk.watching)
                    .toggleStyle(.switch).controlSize(.small)
                    .help("Refresh this local file automatically while the panel is open. Undo restores the prior revision.")
            }
            if !editor.snapshot.hasCADStudio {
                if desk.hasExistingLights {
                    Label("Studio Preview adds lights and may overexpose this scene. Start with a fresh link to use the preset alone.",
                          systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Preview Existing Lighting", systemImage: "camera.aperture") { desk.openPreview?() }
                        .disabled(desk.busy)
                        .accessibilityIdentifier("macpoly.cadlink.previewExisting")
                }
                Menu {
                    Button("Landscape") { desk.studio(.hero) }
                    Button("Square") { desk.studio(.square) }
                    Button("Side View") { desk.studio(.profile) }
                } label: { Label("Studio Preview", systemImage: "camera.aperture") }
                .disabled(!desk.ready || dirty)
                .help("Add area lights, a camera and tabletop in one undoable step, then preview the render.")
                .accessibilityIdentifier("macpoly.cadlink.studio")
            } else {
                Button("Render Preview", systemImage: "camera.aperture") { desk.openPreview?() }
                    .disabled(desk.busy)
            }
            if !link.frames.isEmpty {
                Button(editor.isPlaying ? "Pause Motion" : "Play Motion",
                       systemImage: editor.isPlaying ? "pause.fill" : "play.fill") { editor.togglePlayback() }
                    .disabled(desk.busy || editor.hasActivePreview)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12).background(colors.sidebar, in: RoundedRectangle(cornerRadius: 10))
    }

    private func partPicker(_ link: CADLink, _ part: CADLink.Part) -> some View {
        HStack {
            Picker("Part", selection: Binding(get: { part.id }, set: { desk.selected = $0 })) {
                ForEach(link.parts, id: \.id) { item in Text(item.name).tag(item.id) }
            }
            .disabled(dirty || desk.busy)
            .accessibilityIdentifier("macpoly.cadlink.part")
            Button {
                editor.updateSelection { $0.selectSingleObject(part.objectID) }
                editor.frameSelection()
            } label: { Image(systemName: "viewfinder") }
            .disabled(!desk.ready)
            .help("Frame this part in the viewport")
            .accessibilityLabel("Frame part")
        }
    }

    private func restore(_ part: CADLink.Part?) {
        guard let part else { return }
        do {
            baseline = FinishDraft(try editor.committedSnapshot.cadFinish(id: part.id))
            draft = baseline
            if part.sculpt != nil, let values = try editor.committedSnapshot.cadSculptControls(id: part.id) {
                originalOffset = values
            } else {
                let mm = part.sculpt == nil ? 0 : try editor.committedSnapshot.cadSculptAmount(id: part.id)
                originalOffset = Array(repeating: mm, count: 4)
            }
            resetShape()
        } catch { desk.report(error.localizedDescription, failure: true) }
    }

    private func finishCard(_ part: CADLink.Part) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Finish", systemImage: "paintpalette").font(.headline)
                Spacer()
                ColorPicker("Color", selection: $draft.color, supportsOpacity: false)
            }
            valueSlider("Metallic", $draft.metallic)
            valueSlider("Roughness", $draft.roughness)
            valueSlider("Opacity", $draft.opacity)
            HStack {
                Button("Apply Finish") {
                    desk.commit({ try editor.committedSnapshot.cadFinishCommand(id: part.id, finish: draft.finish) },
                                success: "Updated the finish on \(part.name).")
                }
                .disabled(draft == baseline)
                .accessibilityIdentifier("macpoly.cadlink.finish")
                Button("Restore CAD Finish") {
                    desk.commit({ try editor.committedSnapshot.cadFinishCommand(id: part.id, finish: part.finish) },
                                success: "Restored the MacCad finish on \(part.name).")
                }
                .disabled(baseline == FinishDraft(part.finish) || draft != baseline)
                .help("Remove this part’s local finish overrides.")
            }
        }
        .disabled(!desk.ready || offset != originalOffset)
    }

    private func valueSlider(_ name: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(name).frame(width: 74, alignment: .leading)
            Slider(value: value, in: 0...1).accessibilityLabel(name)
            Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit().frame(width: 44, alignment: .trailing)
        }
    }

    private func shapeCommand(_ part: CADLink.Part) throws -> DocumentCommand {
        let scene = editor.committedSnapshot
        if shaped, part.sculpt?.basis != nil {
            return try scene.cadSculptCommand(id: part.id, controlsMM: offset)
        }
        return try scene.cadSculptCommand(id: part.id, amountMM: offset[0])
    }

    private func resetShape() {
        offset = originalOffset
        shaped = Set(offset).count > 1
    }

    private func setUniform(_ value: Double) {
        offset = Array(repeating: value, count: 4)
    }

    private func shapeSlider(_ label: String, _ value: Binding<Double>, limit: Double) -> some View {
        HStack {
            Text(label).frame(width: 78, alignment: .leading)
            Slider(value: value, in: -limit...limit).accessibilityLabel(label + " in millimeters")
            Text(value.wrappedValue, format: .number.precision(.fractionLength(2)))
                .monospacedDigit().frame(width: 54, alignment: .trailing)
        }
    }

    @ViewBuilder private func sculptCard(_ part: CADLink.Part) -> some View {
        Divider()
        if let region = part.sculpt, part.editable {
            VStack(alignment: .leading, spacing: 8) {
                Label("Sculpt region", systemImage: "point.3.connected.trianglepath.dotted").font(.headline)
                if region.basis != nil {
                    Picker("Shape", selection: Binding(get: { shaped }, set: { independent in
                        if !independent { setUniform(offset.reduce(0, +) / 4) }
                        shaped = independent
                    })) {
                        Text("Uniform").tag(false)
                        Text("Four corners").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .help("Uniform starts at the average of all four corners.")
                }
                if shaped, region.basis != nil {
                    ForEach([2, 3, 0, 1], id: \.self) { index in
                        shapeSlider(corners[index], $offset[index], limit: region.limitMM)
                    }
                } else {
                    shapeSlider("Offset", Binding(get: { offset[0] }, set: setUniform), limit: region.limitMM)
                }
                HStack {
                    Button("Apply Sculpt") {
                        desk.commit({ try shapeCommand(part) }, success: "Updated the selected region on \(part.name).")
                    }
                    .disabled(offset == originalOffset)
                    .accessibilityIdentifier("macpoly.cadlink.sculpt")
                    Button("Zero") { setUniform(0) }
                    Text("±\(region.limitMM.formatted()) mm").foregroundStyle(.secondary)
                }
                Text("Only the region selected in MacCad moves.").font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!desk.ready || draft != baseline)
        } else {
            Label("Fixed shape · finish only", systemImage: "lock").foregroundStyle(.secondary)
        }
    }
}

private struct FinishDraft: Equatable {
    var color: Color = .white
    var metallic = 0.0
    var roughness = 0.5
    var opacity = 1.0

    init() {}

    init(_ value: CADLink.Finish) {
        color = Color(.sRGB, red: value.color[0], green: value.color[1], blue: value.color[2])
        metallic = value.metallic
        roughness = value.roughness
        opacity = value.opacity
    }

    @MainActor var finish: CADLink.Finish {
        get throws {
            guard let rgb = NSColor(color).usingColorSpace(.sRGB) else {
                throw PolyCoreError.invalidOperation("Choose an RGB color.")
            }
            return CADLink.Finish(color: [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { min(1, max(0, Double($0))) },
                                  metallic: metallic, roughness: roughness, opacity: opacity)
        }
    }
}
