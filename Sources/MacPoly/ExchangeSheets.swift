import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyExchange
import PolyJobs
import PolyMetal

// MARK: - The import window, and GLB, USDZ & OBJ export sheets with Explicit Loss-Code Checklists (IO-01 / IO-02)

public struct ExchangeSheetContainerView: View {
    @Bindable var editorState: DocumentEditorState
    let kind: DocumentEditorState.ExchangeSheetKind
    /// Files to import. The user can choose them later.
    let files: [URL]
    private let dismiss: () -> Void
    @Environment(\.colorScheme) private var scheme
    private var colors: StudioColors { editorState.preferences.appearance.palette(scheme: scheme) }

    // GLB & USDZ Export state
    @State private var useAtlas = false
    @State private var exportSelectedOnly: Bool = false
    @State private var includeHiddenRenderEnabled: Bool = true
    @State private var useMotionPivots = false
    @State private var animationClip: ClipID?
    @State private var joinsColors = false
    @State private var unlit = false
    @State private var eightBones = false
    @State private var includesBlinking = true
    @State private var currentPoseFrame: Int = 0
    @State private var approvedLosses: Set<ExchangeLossCode> = []
    @State private var checking: Task<Void, Never>?
    @State private var preflightReport: ExchangeConversionReport = ExchangeConversionReport()

    // OBJ Export state
    @State private var objProfile: OBJAxisProfile = OBJAxisProfile()

    @State private var errorMessage: String?

    public init(editorState: DocumentEditorState, kind: DocumentEditorState.ExchangeSheetKind, files: [URL] = [], joinsColors: Bool = false, unlit: Bool = false,
                dismiss: @escaping () -> Void) {
        self.dismiss = dismiss
        self.editorState = editorState
        self.kind = kind
        self.files = files
        self._currentPoseFrame = State(initialValue: editorState.currentFrame)
        self._joinsColors = State(initialValue: joinsColors)
        self._unlit = State(initialValue: unlit)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            exchangeControls

            if let err = errorMessage {
                Label(err, systemImage: "exclamationmark.octagon.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 13))
        .padding(20)
        .frame(width: isImport ? 760 : 480)
        .background(colors.window)
        .environment(\.studioColors, colors)
        .tint(colors.accent)
        .onAppear {
            runPreflight()
        }
        .onDisappear {
            checking?.cancel()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.exchange.sheet")
    }

    @ViewBuilder
    private var exchangeControls: some View {
        switch kind {
        case .exportGLB(let currentPose):
            sceneExportBody(format: "GLB", currentPose: currentPose)
        case .exportUSDZ(let currentPose):
            sceneExportBody(format: "USDZ", currentPose: currentPose)
        case .exportOBJ:
            objExportBody
        case .importScene: importWindow(.any)
        case .importGLB: importWindow(.glb)
        case .importOBJ: importWindow(.obj)
        case .importFBX: importWindow(.fbx)
        case .importUSD: importWindow(.usd)
        }
    }

    private var isImport: Bool {
        switch kind {
        case .importScene, .importGLB, .importOBJ, .importFBX, .importUSD: true
        case .exportGLB, .exportUSDZ, .exportOBJ: false
        }
    }

    private func importWindow(_ family: SceneImportView.Family) -> some View {
        SceneImportView(editor: editorState, family: family, files: files, dismiss: dismiss)
    }

    private func sheetTitle(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
        .padding(.bottom, 4)
    }

    // MARK: - Scene and current pose export (IO-01)

    private func sceneExportBody(format: String, currentPose: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sheetTitle(currentPose ? "Export This Pose as \(format)" : "Export as \(format)",
                       format == "GLB" ? "For games, the web and most 3D apps." : "For iPhone, iPad, Vision Pro and other Apple apps.")

            if editorState.hasActivePreview {
                Label("The change you are making now is not included yet.", systemImage: "info.circle")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }

            Toggle("Only the selected objects", isOn: $exportSelectedOnly)
                .help("Objects that the selected ones are attached to are included too")
                .disabled(editorState.selection.selectedObjectIDs.isEmpty)
                .onChange(of: exportSelectedOnly) { _, _ in runPreflight() }

            if case .exportGLB = kind {
                Toggle("Include objects that are hidden here but shown in renders", isOn: $includeHiddenRenderEnabled)
                    .onChange(of: includeHiddenRenderEnabled) { _, _ in runPreflight() }
                JoinColorsOption(isOn: $joinsColors, report: checking == nil ? preflightReport.materialJoin : nil)
                    .onChange(of: joinsColors) { _, _ in runPreflight() }
                if editorState.committedSnapshot.hasPointLight {
                    UnlitOption(isOn: $unlit).onChange(of: unlit) { _, _ in runPreflight() }
                }
                if preflightReport.pointsWithMoreBones != nil {
                    EightBonesOption(isOn: $eightBones).onChange(of: eightBones) { _, _ in runPreflight() }
                }
                if !currentPose, editorState.committedSnapshot.hasBlinking, !editorState.committedSnapshot.clips.isEmpty {
                    Toggle("Include automatic blinking", isOn: $includesBlinking)
                        .help("Turn this off when your game blinks the eyes itself")
                        .onChange(of: includesBlinking) { _, _ in runPreflight() }
                        .accessibilityIdentifier("macpoly.exchange.blinking")
                }
                if !currentPose, !editorState.committedSnapshot.clips.isEmpty {
                    if editorState.committedSnapshot.clips.count > 1 {
                        Picker("Clips", selection: $animationClip) {
                            Text("All clips").tag(ClipID?.none)
                            ForEach(editorState.committedSnapshot.clips.values.sorted {
                                $0.name == $1.name ? $0.id < $1.id : $0.name.localizedStandardCompare($1.name) == .orderedAscending
                            }, id: \.id) { clip in
                                Text(clip.name).tag(Optional(clip.id))
                            }
                        }
                        .help("Choose one animation to open directly in Blender or export them all.")
                        .onChange(of: animationClip) { _, _ in runPreflight() }
                        .accessibilityIdentifier("macpoly.exchange.glbClip")
                    }
                    Picker("Animation for", selection: $useMotionPivots) {
                        Text("Most apps").tag(false)
                        Text("Godot").tag(true)
                    }
                        .pickerStyle(.segmented)
                        .onChange(of: useMotionPivots) { _, _ in runPreflight() }
                        .accessibilityIdentifier("macpoly.exchange.motionPivots")
                    Text(useMotionPivots
                        ? "Adds helper objects so that turning and curved motion plays correctly in Godot. Objects that move to a new place are listed below."
                        : "Keeps your objects arranged as they are.")
                        .font(.caption).foregroundStyle(.secondary)
                    if useMotionPivots, let importer = Bundle.main.url(forResource: "godot_import", withExtension: "py") {
                        Button("Show the Godot Import Script in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([importer])
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                        .help("Run python3 godot_import.py Input.glb Output.scn with Godot installed. Keep godot_import.gd beside the script.")
                    }
                }
            }

            if editorState.committedSnapshot.materials.values.contains(where: {
                $0.allTextureBindings.contains(where: { $0.udimTiles != nil })
            }) {
                Toggle("Join image tiles into one image", isOn: $useAtlas)
                    .onChange(of: useAtlas) { _, _ in runPreflight() }
                    .accessibilityIdentifier("macpoly.exchange.atlas")
                Text("Works for four tiles (1001, 1002, 1011 and 1012) of up to 2048 pixels each. Your project keeps its tiles.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if currentPose {
                Stepper("Pose at frame \(currentPoseFrame)", value: $currentPoseFrame, in: 0...max(10_000, editorState.activeClip?.endFrame ?? 0, editorState.currentFrame))
                    .accessibilityIdentifier("macpoly.exchange.poseFrame")
                    .onChange(of: currentPoseFrame) { _, _ in runPreflight() }
            }

            if checking != nil { ProgressView("Checking export…") } else { lossChecklistView }

            HStack {
                Button("Cancel", action: dismiss).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Export \(format)…") {
                    performExport(format)
                }
                .buttonStyle(.studioPrimary)
                .disabled(checking != nil || preflightReport.isBlocked || !allRequiredLossesApproved)
                .accessibilityIdentifier("macpoly.exchange.confirmExport")
            }
        }
    }

    // MARK: - OBJ Export (IO-02)

    private var objExportBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            sheetTitle("Export as OBJ", "Shape and basic materials for almost any 3D app.")

            Toggle("Only the selected objects", isOn: $exportSelectedOnly)
                .help("Objects that the selected ones are attached to are included too")
                .disabled(editorState.selection.selectedObjectIDs.isEmpty)
                .onChange(of: exportSelectedOnly) { _, _ in runPreflight() }

            HStack {
                Picker("Units", selection: $objProfile.sourceUnit) {
                    ForEach(LengthUnit.allCases, id: \.self) { u in Text(u.rawValue.capitalized).tag(u) }
                }
                Picker("Up is", selection: $objProfile.upAxis) {
                    ForEach(Axis3D.allCases, id: \.self) { a in Text(a.rawValue.uppercased()).tag(a) }
                }
            }
            Toggle("Flip images vertically (most apps expect this)", isOn: $objProfile.flipV)

            if checking != nil { ProgressView("Checking export…") } else { lossChecklistView }

            HStack {
                Button("Cancel", action: dismiss).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Export OBJ…") {
                    performExport("OBJ")
                }
                .buttonStyle(.studioPrimary)
                .disabled(checking != nil || preflightReport.isBlocked || !allRequiredLossesApproved)
                .accessibilityIdentifier("macpoly.exchange.confirmExportOBJ")
            }
        }
    }

    // MARK: - Loss-Code Checklist (IO-01 / IO-02)

    private var allRequiredLossesApproved: Bool {
        preflightReport.requiredLossCodes.isSubset(of: approvedLosses)
    }

    private static func question(_ code: ExchangeLossCode) -> String {
        switch code {
        case .lighting: "Export without some of the lighting"
        case .optics: "Export without some camera settings"
        case .materials: "Export with simpler materials"
        case .animation: "Export without some of the animation"
        case .hierarchy: "Export with a changed object arrangement"
        }
    }

    /// What the file cannot hold. Every row has to be ticked before Export works, so the rows are always in view.
    private var lossChecklistView: some View {
        let codes = preflightReport.requiredLossCodes.sorted { $0.rawValue < $1.rawValue }
        let notes = preflightReport.warnings.map(\.message) + preflightReport.informationalNotes
        return VStack(alignment: .leading, spacing: 10) {
            if preflightReport.isBlocked {
                Label("This cannot be exported yet", systemImage: "xmark.octagon.fill").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.red)
                scrolling(preflightReport.errors.map(\.message))
            } else if codes.isEmpty, !preflightReport.losses.isEmpty {
                Text("Some details will change in this file").font(.system(size: 13, weight: .semibold))
                scrolling(preflightReport.losses.map(\.message))
            } else if codes.isEmpty {
                Label("Everything in the scene fits in this file", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.green)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text("This file type cannot hold everything").font(.system(size: 13, weight: .semibold))
                    Text(codes.count == 1 ? "Tick the box to go ahead. Your project does not change."
                                          : "Tick each box to go ahead. Your project does not change.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                ForEach(codes, id: \.self) { code in
                    let details = preflightReport.losses.filter { $0.code == code }.map(\.message)
                    Toggle(isOn: Binding(
                        get: { approvedLosses.contains(code) },
                        set: { checked in
                            if checked { approvedLosses.insert(code) } else { approvedLosses.remove(code) }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.question(code)).font(.system(size: 13, weight: .medium))
                            Text(details.joined(separator: "\n")).font(.system(size: 11.5)).foregroundStyle(.secondary)
                                .lineLimit(codes.count > 2 ? 2 : 4).help(details.joined(separator: "\n"))
                        }
                    }
                    .accessibilityIdentifier("macpoly.exchange.loss.\(code.rawValue)")
                }
            }
            if let changes = preflightReport.motionPathChanges, !changes.isEmpty {
                scrolling(changes.map { "\($0.originalPath.joined(separator: " / ")) is now \($0.exportedPath.joined(separator: " / "))" })
            }
            if !notes.isEmpty {
                DisclosureGroup(notes.count == 1 ? "1 note" : "\(notes.count) notes") { scrolling(notes) }
                    .font(.system(size: 12))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    /// Long reports scroll in a small area of their own and never push the choices away.
    @ViewBuilder private func scrolling(_ lines: [String]) -> some View {
        let text = Text(lines.joined(separator: "\n")).font(.system(size: 12)).foregroundStyle(.secondary)
            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        if lines.count > 4 { ScrollView { text }.frame(height: 90) } else { text.fixedSize(horizontal: false, vertical: true) }
    }

    // MARK: - Actions

    private var sceneToExport: DocumentSnapshot {
        includesBlinking ? editorState.committedSnapshot : editorState.committedSnapshot.withoutBlinking()
    }

    private var exportIDs: Set<ObjectID>? {
        exportSelectedOnly ? Set(editorState.selection.selectedObjectIDs) : nil
    }

    private func glbOptions(currentPose: Bool) -> GLBExportOptions {
        var options = GLBExportOptions(
            selectedObjectIDs: exportIDs,
            currentPoseFrame: currentPose ? currentPoseFrame : nil,
            clipID: currentPose ? editorState.activeClip?.id : animationClip,
            includeHiddenRenderEnabled: includeHiddenRenderEnabled,
            approvedLosses: approvedLosses,
            evaluator: nil,
            useMotionPivots: useMotionPivots
        )
        options.joinsColors = joinsColors
        options.unlit = unlit
        options.eightBones = eightBones
        return options
    }

    private func usdOptions(currentPose: Bool) -> USDExportOptions {
        USDExportOptions(
            selectedObjectIDs: exportIDs,
            includeAnimation: !currentPose,
            currentPoseFrame: currentPose ? currentPoseFrame : nil,
            clipID: editorState.activeClip?.id,
            approvedLosses: approvedLosses,
            evaluator: nil
        )
    }

    private enum Format: Sendable {
        case glb(GLBExportOptions), usdz(USDExportOptions), obj(OBJExportOptions)

        func review(_ doc: DocumentSnapshot) -> ExchangeConversionReport {
            switch self {
            case .glb(let opts): GLBExporter.preflightGLBExport(snapshot: doc, options: opts).notingReferencePictures(in: doc).notingHeldObjects(in: doc, selection: opts.selectedObjectIDs)
            case .usdz(let opts): USDExporter.preflightUSDExport(snapshot: doc, options: opts).notingReferencePictures(in: doc).notingHeldObjects(in: doc, selection: opts.selectedObjectIDs)
            case .obj(let opts): OBJExchange.preflightOBJExport(snapshot: doc, options: opts).notingReferencePictures(in: doc).notingHeldObjects(in: doc, selection: opts.selectedObjectIDs)
            }
        }

        func encode(_ doc: DocumentSnapshot) throws -> Data {
            switch self {
            case .glb(let opts): try GLBExporter.exportGLB(snapshot: doc, options: opts).data
            case .usdz(let opts): try USDExporter.exportUSDZ(snapshot: doc, options: opts).0
            case .obj(let opts): try OBJExchange.exportOBJ(snapshot: doc, options: opts).data
            }
        }
    }

    private var output: Format? {
        switch kind {
        case .exportGLB(let pose): .glb(glbOptions(currentPose: pose))
        case .exportUSDZ(let pose): .usdz(usdOptions(currentPose: pose))
        case .exportOBJ: .obj(.init(selectedObjectIDs: exportIDs, approvedLosses: approvedLosses,
                                    axisProfile: objProfile, includeHiddenRenderEnabled: includeHiddenRenderEnabled))
        default: nil
        }
    }

    private func runPreflight() {
        checking?.cancel()
        errorMessage = nil
        approvedLosses.removeAll()
        guard let output else { return }
        let snapshot = sceneToExport
        let atlas = useAtlas
        checking = Task {
            let worker = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                let doc = try atlas ? snapshot.atlasingUDIM2x2() : snapshot
                try Task.checkCancellation()
                return output.review(doc)
            }
            let result = await withTaskCancellationHandler(operation: { await worker.result },
                                                            onCancel: { worker.cancel() })
            guard !Task.isCancelled else { return }
            checking = nil
            switch result {
            case .success(let review): preflightReport = review
            case .failure(let error):
                preflightReport = ExchangeConversionReport(isBlocked: true)
                errorMessage = error.localizedDescription
            }
        }
    }

    private func performExport(_ format: String) {
        guard let output, checking == nil else { return }
        let snapshot = sceneToExport
        let atlas = useAtlas
        let panel = NSSavePanel()
        let ext = format.lowercased()
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
        panel.nameFieldStringValue = "\(snapshot.name).\(ext)"
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        dismiss()
        ExportProgress("Export \(format)").run({ progress in
            await progress.update("Preparing \(format)…")
            let doc = try atlas ? snapshot.atlasingUDIM2x2() : snapshot
            try Task.checkCancellation()
            let data = try output.encode(doc)
            await progress.update("Writing \(format)…")
            try Task.checkCancellation()
            try data.write(to: destination, options: .atomic)
            return "Exported \(destination.lastPathComponent)."
        }) { [weak editorState] message in editorState?.statusBannerMessage = message }
    }
}

/// Commands retain a single immutable snapshot, even if the user switches
/// documents. Only prompts, status and the cancel button touch AppKit.
@MainActor
final class ExportProgress: NSObject {
    private let panel = NSPanel(contentRect: .init(x: 0, y: 0, width: 400, height: 112),
                                styleMask: [.titled, .utilityWindow], backing: .buffered, defer: false)
    private let label = NSTextField(labelWithString: "Checking export options…")
    private let cancel = NSButton(title: "Cancel", target: nil, action: nil)
    private var task: Task<Void, Never>?
    private let resetNotice = GraphicsResetNotice()

    init(_ title: String) {
        super.init()
        panel.title = title
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        label.frame = NSRect(x: 18, y: 70, width: 364, height: 22)
        let bar = NSProgressIndicator(frame: NSRect(x: 18, y: 50, width: 364, height: 14))
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        cancel.frame = NSRect(x: 280, y: 8, width: 110, height: 34)
        cancel.target = self
        cancel.action = #selector(stop)
        cancel.setAccessibilityIdentifier("macpoly.export.stop")
        let line = NSHostingView(rootView: GraphicsResetLine(notice: resetNotice, size: 11).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading))
        line.frame = NSRect(x: 18, y: 8, width: 256, height: 36)
        for view in [label, bar, cancel, line] as [NSView] { panel.contentView?.addSubview(view) }
    }

    @objc private func stop() {
        cancel.isEnabled = false
        label.stringValue = "Cancelling…"
        task?.cancel()
    }

    func update(_ text: String) {
        if cancel.isEnabled { label.stringValue = text }
    }

    func run(_ work: @escaping @Sendable (ExportProgress) async throws -> String,
             completion: @escaping @MainActor (String) -> Void) {
        panel.center()
        panel.orderFront(nil)
        let listener = resetNotice.begin()
        task = Task.detached(priority: .userInitiated) { [self] in
            let message: String
            do {
                message = try await GraphicsResetReport.listening(listener) { try await work(self) }
            } catch {
                let cancelled = Task.isCancelled || error is CancellationError
                message = cancelled ? "Export cancelled." : "Export failed. \(error.localizedDescription)"
                if !cancelled { await self.showFailure(message) }
            }
            await MainActor.run {
                resetNotice.end()
                panel.orderOut(nil)
                task = nil
                completion(message)
            }
        }
    }

    private func showFailure(_ message: String) {
        panel.orderOut(nil)
        let alert = NSAlert()
        alert.messageText = "Export failed"
        alert.informativeText = message
        alert.runModal()
    }

    func approve(_ reports: [(String, ExchangeConversionReport)]) throws {
        try Task.checkCancellation()
        let blocked = reports.contains { $0.1.isBlocked }
        let messages = reports.flatMap { name, report in
            if blocked { return report.errors.map { "\(name): \($0.message)" } }
            return report.losses.map { "\(name): \($0.message)" }
        }
        guard blocked || !messages.isEmpty else { return }
        panel.orderOut(nil)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = blocked ? "This cannot be exported yet" : "These files cannot hold everything"
        alert.informativeText = messages.joined(separator: "\n\n")
        alert.addButton(withTitle: "Cancel")
        if !blocked { alert.addButton(withTitle: "Export Anyway") }
        guard alert.runModal() == .alertSecondButtonReturn, !blocked else { throw CancellationError() }
        panel.orderFront(nil)
    }

    static func deliver(_ snapshot: DocumentSnapshot, to parent: URL, showcaseSamples: Int? = nil,
                        completion: @escaping @MainActor (String) -> Void) {
        ExportProgress("Deliver \(snapshot.name)").run({ progress in
            let review = try AssetDelivery.Review(snapshot: snapshot)
            try await progress.approve([("GLB", review.glb), ("USDZ", review.usdz), ("OBJ", review.obj)])
            let output = try AssetDelivery.publish(snapshot: snapshot, approved: review,
                in: parent, showcaseSamples: showcaseSamples) { step in
                    Task { @MainActor in progress.update(step.rawValue + "…") }
                }
            return "Delivered \(output.lastPathComponent) to \(parent.lastPathComponent)."
        }, completion: completion)
    }
}

extension StudioWindowController {
    @objc func exportCharacterAction(_ sender: Any?) {
        guard window?.attachedSheet == nil else { return }
        macPolyDocument.afterMaterialEdits { [weak self] in self?.exportActiveCharacter() }
    }

    private func exportActiveCharacter() {
        guard !state.hasActivePreview, let body = state.activeObject else {
            state.reportTransientError("Finish the current edit and select a rigged character.")
            return
        }
        let scene = state.committedSnapshot
        let ids: Set<ObjectID>
        do { ids = try scene.characterGLBSelection(body.id) }
        catch { state.reportTransientError(error.localizedDescription); return }
        let clip = state.activeClip
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "glb") ?? .data]
        panel.title = "Export Character for Blender or Games"
        panel.message = "\(ids.count) objects · " + (clip?.name ?? "All clips") + " · GLB with skin weights and shapes"
        panel.nameFieldStringValue = body.name.replacingOccurrences(of:"/", with:"-") + ".glb"
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        let options = GLBExportOptions(selectedObjectIDs:ids, clipID:clip?.id)
        ExportProgress("Export Character").run({ progress in
            let report = GLBExporter.preflightGLBExport(snapshot:scene, options:options)
            try await progress.approve([("Character",report)])
            var approved = options
            approved.approvedLosses = report.requiredLossCodes
            try Task.checkCancellation()
            let result = try GLBExporter.exportGLB(snapshot:scene, options:approved)
            try Task.checkCancellation()
            try result.data.write(to:destination, options:.atomic)
            return "Exported \(destination.lastPathComponent)."
        }) { [weak self] in self?.state.statusBannerMessage = $0 }
    }
}
