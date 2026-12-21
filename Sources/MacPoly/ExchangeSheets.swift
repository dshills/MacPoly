import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyExchange

// MARK: - GLB, USDZ & OBJ Import/Export Sheets with Explicit Loss-Code Checklists (IO-01 / IO-02)

public struct ExchangeSheetContainerView: View {
    @Bindable var editorState: DocumentEditorState
    let kind: DocumentEditorState.ExchangeSheetKind
    private let dismiss: () -> Void

    // GLB & USDZ Export state
    @State private var useAtlas = false
    @State private var exportSelectedOnly: Bool = false
    @State private var includeHiddenRenderEnabled: Bool = true
    @State private var useMotionPivots = false
    @State private var currentPoseFrame: Int = 0
    @State private var approvedLosses: Set<ExchangeLossCode> = []
    @State private var preflightReport: ExchangeConversionReport = ExchangeConversionReport()

    // GLB Import state
    @State private var importSourceURL: URL?
    @State private var importFPS: Int = 24
    @State private var allowPartialPreview: Bool = false

    // OBJ Import / Export state
    @State private var objProfile: OBJAxisProfile = OBJAxisProfile()
    @State private var objPreviewBounds: BoundingBox3d = .empty

    @State private var errorMessage: String?

    public init(editorState: DocumentEditorState, kind: DocumentEditorState.ExchangeSheetKind,
                dismiss: @escaping () -> Void) {
        self.dismiss = dismiss
        self.editorState = editorState
        self.kind = kind
        self._currentPoseFrame = State(initialValue: editorState.currentFrame)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch kind {
            case .exportGLB(let currentPose):
                sceneExportBody(format: "GLB", currentPose: currentPose)
            case .exportUSDZ(let currentPose):
                sceneExportBody(format: "USDZ", currentPose: currentPose)
            case .importGLB:
                glbImportBody
            case .exportOBJ:
                objExportBody
            case .importOBJ:
                objImportBody
            }

            if let err = errorMessage {
                Label(err, systemImage: "exclamationmark.octagon.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(16)
        .frame(width: 540)
        .onAppear { runPreflight() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.exchange.sheet")
    }

    // MARK: - Scene and current pose export (IO-01)

    private func sceneExportBody(format: String, currentPose: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(currentPose ? "Export Current Pose as \(format)" : "Export Scene as \(format)")
                .font(.headline)

            if editorState.hasActivePreview {
                Label("Active live preview will be excluded — export uses the last committed revision.", systemImage: "info.circle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            Toggle("Export Selected Objects Only (with required ancestors)", isOn: $exportSelectedOnly)
                .disabled(editorState.selection.selectedObjectIDs.isEmpty)
                .onChange(of: exportSelectedOnly) { _, _ in runPreflight() }

            if case .exportGLB = kind {
                Toggle("Include Viewport-Hidden Render-Enabled Objects", isOn: $includeHiddenRenderEnabled)
                    .onChange(of: includeHiddenRenderEnabled) { _, _ in runPreflight() }
                if !currentPose {
                    Picker("Motion hierarchy", selection: $useMotionPivots) {
                        Text("Original paths").tag(false)
                        Text("Godot 30 Hz pivots").tag(true)
                    }
                        .pickerStyle(.segmented)
                        .onChange(of: useMotionPivots) { _, _ in runPreflight() }
                        .accessibilityIdentifier("macpoly.exchange.motionPivots")
                    Text(useMotionPivots
                        ? "Adds parents and changes local keys for supported orbits and quadratic paths. Update any paths that start with a root shown below."
                        : "Keeps the original hierarchy. For curved motion in Godot, bake at 240 Hz and check the result.")
                        .font(.caption).foregroundStyle(.secondary)
                    if !useMotionPivots, let importer = Bundle.main.url(forResource: "godot_import", withExtension: "py") {
                        Button("Show Godot 240 Hz conversion script in Finder") {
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
                Toggle("Combine 2 × 2 UDIMs in an export copy", isOn: $useAtlas)
                    .onChange(of: useAtlas) { _, _ in runPreflight() }
                    .accessibilityIdentifier("macpoly.exchange.atlas")
                Text("Combines 1001, 1002, 1011 and 1012. Each tile may be up to 2048². The native file keeps its tiles.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if currentPose {
                Stepper("Frozen Pose Frame: \(currentPoseFrame)", value: $currentPoseFrame, in: 0...max(10_000, editorState.activeClip?.endFrame ?? 0, editorState.currentFrame))
                    .accessibilityIdentifier("macpoly.exchange.poseFrame")
                    .onChange(of: currentPoseFrame) { _, _ in runPreflight() }
            }

            lossChecklistView

            HStack {
                Button("Cancel", action: dismiss).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Export \(format)…") {
                    performSceneExport(format: format, currentPose: currentPose)
                }
                .buttonStyle(.borderedProminent)
                .disabled(preflightReport.isBlocked || !allRequiredLossesApproved)
                .accessibilityIdentifier("macpoly.exchange.confirmExport")
            }
        }
    }

    // MARK: - OBJ Export (IO-02)

    private var objExportBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Export Wavefront OBJ")
                .font(.headline)

            Toggle("Export Selected Objects Only", isOn: $exportSelectedOnly)
                .disabled(editorState.selection.selectedObjectIDs.isEmpty)
                .onChange(of: exportSelectedOnly) { _, _ in runPreflight() }

            HStack {
                Picker("Target Unit", selection: $objProfile.sourceUnit) {
                    ForEach(LengthUnit.allCases, id: \.self) { u in Text(u.rawValue.capitalized).tag(u) }
                }
                Picker("Up Axis", selection: $objProfile.upAxis) {
                    ForEach(Axis3D.allCases, id: \.self) { a in Text("+\(a.rawValue.uppercased()) Up").tag(a) }
                }
            }
            Toggle("Flip V Coordinate (Top-Left → Bottom-Left OBJ)", isOn: $objProfile.flipV)

            lossChecklistView

            HStack {
                Button("Cancel", action: dismiss).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Export OBJ…") {
                    performOBJExport()
                }
                .buttonStyle(.borderedProminent)
                .disabled(preflightReport.isBlocked || !allRequiredLossesApproved)
                .accessibilityIdentifier("macpoly.exchange.confirmExportOBJ")
            }
        }
    }

    // MARK: - GLB Import (IO-01)

    private var glbImportBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Import GLB (glTF 2.0)")
                .font(.headline)

            HStack {
                Text(importSourceURL?.lastPathComponent ?? "No GLB file chosen")
                    .foregroundStyle(importSourceURL == nil ? .secondary : .primary)
                Spacer()
                Button("Choose GLB…") {
                    chooseImportFile(extensions: ["glb"])
                }
            }

            Stepper("Animation Import Rate: \(importFPS) fps", value: $importFPS, in: 1...120)
            Toggle("Allow Labeled Partial Preview if Unsupported Features Found", isOn: $allowPartialPreview)

            HStack {
                Button("Cancel", action: dismiss).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Import into New Document") {
                    performGLBImport()
                }
                .buttonStyle(.borderedProminent)
                .disabled(importSourceURL == nil)
                .accessibilityIdentifier("macpoly.exchange.confirmImportGLB")
            }
        }
    }

    // MARK: - OBJ Import with Live Bounds Preview (IO-02)

    private var objImportBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Import Wavefront OBJ")
                .font(.headline)

            HStack {
                Text(importSourceURL?.lastPathComponent ?? "No OBJ file chosen")
                    .foregroundStyle(importSourceURL == nil ? .secondary : .primary)
                Spacer()
                Button("Choose OBJ…") {
                    chooseImportFile(extensions: ["obj"])
                    refreshOBJBoundsPreview()
                }
            }

            HStack {
                Picker("Source Unit", selection: $objProfile.sourceUnit) {
                    ForEach(LengthUnit.allCases, id: \.self) { u in Text(u.rawValue.capitalized).tag(u) }
                }
                .onChange(of: objProfile.sourceUnit) { _, _ in refreshOBJBoundsPreview() }

                Picker("Up Axis", selection: $objProfile.upAxis) {
                    ForEach(Axis3D.allCases, id: \.self) { a in Text("+\(a.rawValue.uppercased()) Up").tag(a) }
                }
                .onChange(of: objProfile.upAxis) { _, _ in refreshOBJBoundsPreview() }
            }

            Toggle("Flip V Coordinate (Bottom-Left OBJ → Top-Left Native)", isOn: $objProfile.flipV)

            GroupBox("Native Bounds Preview (Meters, +Y Up)") {
                if objPreviewBounds.isValid {
                    let ext = objPreviewBounds.extents
                    Text(String(format: "Width (X): %.3f m · Height (Y): %.3f m · Depth (Z): %.3f m", ext.x, ext.y, ext.z))
                        .font(.caption.monospacedDigit())
                        .accessibilityIdentifier("macpoly.exchange.objBoundsPreview")
                } else {
                    Text("Choose an OBJ file to preview converted bounds before importing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Button("Cancel", action: dismiss).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Import into Scene") {
                    performOBJImport()
                }
                .buttonStyle(.borderedProminent)
                .disabled(importSourceURL == nil)
                .accessibilityIdentifier("macpoly.exchange.confirmImportOBJ")
            }
        }
    }

    // MARK: - Loss-Code Checklist (IO-01 / IO-02)

    private var allRequiredLossesApproved: Bool {
        preflightReport.requiredLossCodes.isSubset(of: approvedLosses)
    }

    private var lossChecklistView: some View {
        GroupBox("Conversion Preflight & Required Loss Approvals") {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if !preflightReport.errors.isEmpty {
                        ForEach(preflightReport.errors, id: \.id) { err in
                            Label(err.message, systemImage: "xmark.octagon.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }

                    if let changes = preflightReport.motionPathChanges {
                        ForEach(changes, id: \.objectID) { change in
                            Text("\(change.originalPath.joined(separator: " / ")) → \(change.exportedPath.joined(separator: " / "))")
                                .font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                    if !preflightReport.isBlocked && preflightReport.losses.isEmpty {
                        Label("No lossy conversions detected.", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else if !preflightReport.isBlocked {
                        Text("Approve each class of omission before writing")
                            .font(.caption.weight(.semibold))
                        ForEach(Array(preflightReport.requiredLossCodes).sorted(by: { $0.rawValue < $1.rawValue }), id: \.self) { code in
                            let detail = preflightReport.losses.filter { $0.code == code }
                                .map(\.message).joined(separator: "\n")
                            Toggle(isOn: Binding(
                                get: { approvedLosses.contains(code) },
                                set: { checked in
                                    if checked { approvedLosses.insert(code) } else { approvedLosses.remove(code) }
                                }
                            )) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Approve '\(code.rawValue)' omission").font(.caption.weight(.semibold))
                                    Text(detail).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityIdentifier("macpoly.exchange.loss.\(code.rawValue)")
                        }
                    }

                    if !preflightReport.warnings.isEmpty {
                        Divider()
                        ForEach(preflightReport.warnings, id: \.id) { warn in
                            Label(warn.message, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }

                    if !preflightReport.informationalNotes.isEmpty {
                        Divider()
                        ForEach(preflightReport.informationalNotes, id: \.self) { note in
                            Text("• \(note)").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 190)
        }
    }

    // MARK: - Actions

    private var exportIDs: Set<ObjectID>? {
        exportSelectedOnly ? Set(editorState.selection.selectedObjectIDs) : nil
    }

    private func glbOptions(currentPose: Bool) -> GLBExportOptions {
        GLBExportOptions(
            selectedObjectIDs: exportIDs,
            currentPoseFrame: currentPose ? currentPoseFrame : nil,
            clipID: currentPose ? editorState.activeClip?.id : nil,
            includeHiddenRenderEnabled: includeHiddenRenderEnabled,
            approvedLosses: approvedLosses,
            evaluator: editorState.evaluator,
            useMotionPivots: useMotionPivots
        )
    }

    private func usdOptions(currentPose: Bool) -> USDExportOptions {
        USDExportOptions(
            selectedObjectIDs: exportIDs,
            includeAnimation: !currentPose,
            currentPoseFrame: currentPose ? currentPoseFrame : nil,
            clipID: editorState.activeClip?.id,
            approvedLosses: approvedLosses,
            evaluator: editorState.evaluator
        )
    }

    private func runPreflight() {
        errorMessage = nil
        approvedLosses.removeAll()
        let snapshot: DocumentSnapshot
        do {
            let original = editorState.committedSnapshot
            snapshot = try useAtlas ? original.atlasingUDIM2x2() : original
        } catch {
            preflightReport = ExchangeConversionReport(isBlocked: true)
            errorMessage = error.localizedDescription
            return
        }
        switch kind {
        case .exportGLB(let currentPose):
            preflightReport = preflightGLBExport(snapshot: snapshot, options: glbOptions(currentPose: currentPose))
        case .exportUSDZ(let currentPose):
            preflightReport = USDExporter.preflightUSDExport(snapshot: snapshot, options: usdOptions(currentPose: currentPose))
        case .exportOBJ:
            let opts = OBJExportOptions(
                selectedObjectIDs: exportIDs,
                approvedLosses: approvedLosses,
                axisProfile: objProfile,
                includeHiddenRenderEnabled: includeHiddenRenderEnabled,
                evaluator: editorState.evaluator
            )
            preflightReport = preflightOBJExport(snapshot: editorState.committedSnapshot, options: opts)
        case .importGLB, .importOBJ:
            break
        }
    }

    private func performSceneExport(format: String, currentPose: Bool) {
        let snapshot = editorState.committedSnapshot
        let panel = NSSavePanel()
        let fileExtension = format.lowercased()
        panel.allowedContentTypes = [UTType(filenameExtension: fileExtension) ?? .data]
        panel.nameFieldStringValue = "\(snapshot.name).\(fileExtension)"
        guard panel.runModal() == .OK, let destURL = panel.url else { return }

        do {
            let snapshot = try useAtlas ? snapshot.atlasingUDIM2x2() : snapshot
            switch kind {
            case .exportGLB:
                _ = try exportGLB(snapshot: snapshot, to: destURL, options: glbOptions(currentPose: currentPose))
            case .exportUSDZ:
                let (data, _) = try USDExporter.exportUSDZ(snapshot: snapshot, options: usdOptions(currentPose: currentPose))
                try data.write(to: destURL, options: .atomic)
            default:
                return
            }
            editorState.statusBannerMessage = "Exported \(format) to \(destURL.lastPathComponent)."
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func performOBJExport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "obj") ?? .plainText]
        panel.nameFieldStringValue = "\(editorState.committedSnapshot.name).obj"
        guard panel.runModal() == .OK, let destURL = panel.url else { return }

        let opts = OBJExportOptions(
            selectedObjectIDs: exportSelectedOnly ? Set(editorState.selection.selectedObjectIDs) : nil,
            approvedLosses: approvedLosses,
            axisProfile: objProfile,
            includeHiddenRenderEnabled: includeHiddenRenderEnabled,
            evaluator: editorState.evaluator
        )
        do {
            _ = try exportOBJ(snapshot: editorState.committedSnapshot, to: destURL, options: opts)
            editorState.statusBannerMessage = "Exported OBJ to \(destURL.lastPathComponent)."
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func chooseImportFile(extensions: [String]) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK {
            importSourceURL = panel.url
            errorMessage = nil
        }
    }

    private func refreshOBJBoundsPreview() {
        guard let url = importSourceURL else { return }
        do {
            let data = try Data(contentsOf: url)
            objPreviewBounds = try previewOBJBounds(data: data, axisProfile: objProfile)
            errorMessage = nil
        } catch {
            objPreviewBounds = .empty
            errorMessage = error.localizedDescription
        }
    }

    private func performGLBImport() {
        guard let url = importSourceURL else { return }
        do {
            let result = try importGLB(from: url, options: GLBImportOptions(defaultFPS: importFPS, allowPartialPreview: allowPartialPreview))
            mergeImportedSnapshot(result.snapshot, label: "Import \(url.lastPathComponent)")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func performOBJImport() {
        guard let url = importSourceURL else { return }
        do {
            let result = try importOBJ(from: url, axisProfile: objProfile, allowPartialPreview: false)
            mergeImportedSnapshot(result.snapshot, label: "Import \(url.lastPathComponent)")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func mergeImportedSnapshot(_ imported: DocumentSnapshot, label: String) {
        // Add imported images, materials, and objects cleanly through DocumentReducer commits
        for img in imported.images.values {
            _ = editorState.commit(.addImage(image: img))
        }
        for mat in imported.materials.values {
            _ = editorState.commit(.createMaterial(material: mat))
        }
        for oid in imported.objectOrder {
            guard var obj = imported.objects[oid] else { continue }
            obj.collectionID = editorState.snapshot.rootCollectionID
            let mesh: MeshHandle?
            let meshName: String?
            if case .mesh(let mData) = obj.kind {
                mesh = imported.meshes[mData.meshID]
                meshName = imported.meshNames[mData.meshID] ?? obj.name
            } else {
                mesh = nil
                meshName = nil
            }
            _ = editorState.commit(.addObject(object: obj, mesh: mesh, meshName: meshName))
        }
        for clip in imported.clips.values {
            _ = editorState.commit(.createClip(clip: clip))
        }
        editorState.statusBannerMessage = "\(label) complete."
        editorState.frameVisibleScene()
    }
}

// Multi-format publishers must check every output before the first destination is touched.
struct BundleExportApproval: Sendable {
    let glb: Set<ExchangeLossCode>
    let usdz: Set<ExchangeLossCode>
    let obj: Set<ExchangeLossCode>

    @MainActor
    static func request(snapshot: DocumentSnapshot) -> Self? {
        let glb = GLBExporter.preflightGLBExport(snapshot: snapshot)
        let usdz = USDExporter.preflightUSDExport(snapshot: snapshot)
        let obj = OBJExchange.preflightOBJExport(snapshot: snapshot)
        let reports = [("GLB", glb), ("USDZ", usdz), ("OBJ", obj)]
        let blocked = reports.contains { $0.1.isBlocked }
        let messages = reports.flatMap { name, report in
            if blocked { return report.errors.map { "\(name) · \($0.message)" } }
            return report.losses.map { "\(name) · \($0.code.rawValue) · \($0.message)" }
        }
        if blocked || !messages.isEmpty {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = blocked ? "Export blocked" : "Review conversion losses"
            alert.informativeText = messages.joined(separator: "\n\n")
            alert.addButton(withTitle: "Cancel")
            if !blocked { alert.addButton(withTitle: "Approve Listed Losses and Export") }
            guard alert.runModal() == .alertSecondButtonReturn, !blocked else { return nil }
        }
        return Self(glb: glb.requiredLossCodes, usdz: usdz.requiredLossCodes, obj: obj.requiredLossCodes)
    }
}
