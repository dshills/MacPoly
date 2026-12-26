import SwiftUI
import PolyCore
import PolyEvaluation

struct QuadRemeshRequest: Identifiable {
    let id: ObjectID
}

struct QuadRemeshSheet: View {
    let editor: DocumentEditorState
    let request: QuadRemeshRequest
    @Environment(\.dismiss) private var dismiss
    @State private var settings: QuadRemeshSettings
    @State private var transferRig = true
    @State private var guideID: ObjectID?
    @State private var destination = QuadRemeshDestination.newObject
    @State private var progress: Double?
    @State private var job: Task<Void, Never>?
    @State private var issue: String?

    init(editor: DocumentEditorState, request: QuadRemeshRequest) {
        self.editor = editor
        self.request = request
        let faces = editor.snapshot.objects[request.id]?.kind.meshData.flatMap { editor.snapshot.meshes[$0.meshID] }?.faceCount ?? 0
        _settings = State(initialValue: QuadRemeshSettings(targetFaces: min(10_000, max(500, faces / 20))))
    }

    private var name: String { editor.snapshot.objects[request.id]?.name ?? "" }

    private var canTransfer: Bool {
        destination == .newObject && editor.snapshot.objects[request.id]?.kind.meshData?.skinBinding != nil
    }

    private var guides: [SceneObject] {
        let scene = editor.snapshot
        return scene.objectOrder.compactMap { id in
            guard id != request.id, let object = scene.objects[id], let mesh = object.kind.meshData?.meshID,
                  case .curve = scene.geometrySources[mesh] else { return nil }
            return object
        }
    }

    private func start() {
        issue = nil
        let scene = editor.snapshot, id = request.id, guideID = guideID, destination = destination
        let transfer = transferRig, frame = editor.currentFrame
        var prepared = self.settings
        do {
            if let guideID { prepared.flowGuide = try QuadRemeshSettings.guide(guideID, for: id, in: scene) }
            try prepared.validate()
            try destination.check(id, in: scene)
        } catch { issue = error.localizedDescription; return }
        let settings = prepared
        progress = 0
        let (steps, report) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        let work = Task.detached(priority: .userInitiated) {
            defer { report.finish() }
            return try SceneEvaluator(particles: .hidden).prepareQuadRemesh(
                objectID: id, in: scene, settings: settings, destination: destination, transferRig: transfer, frame: frame
            ) { report.yield($0); return true }
        }
        job = Task {
            await withTaskCancellationHandler {
                for await step in steps { progress = step }
                let result = await work.result
                progress = nil
                job = nil
                guard !Task.isCancelled else { return }
                do {
                    let output = try result.get(), now = editor.snapshot
                    // Automation can edit the document while the sheet is open.
                    if let guideID, try QuadRemeshSettings.guide(guideID, for: id, in: now) != settings.flowGuide {
                        issue = "The flow guide moved while remeshing. Run it again."
                        return
                    }
                    guard now.documentID == scene.documentID, now.revision == scene.revision, now.objects[id] == scene.objects[id],
                          let data = now.objects[id]?.kind.meshData,
                          now.meshes[data.meshID] == scene.meshes[data.meshID] else {
                        issue = "The object changed while remeshing. Run it again."
                        return
                    }
                    if editor.commit(output.command) {
                        editor.statusBannerMessage = "Quad Remesh: \(output.summary)."
                        dismiss()
                    } else { issue = editor.statusBannerMessage }
                } catch is CancellationError {
                } catch { issue = error.localizedDescription }
            } onCancel: { work.cancel() }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Quad Remesh").font(.title2.bold())
            Text("Rebuild '\(name)' with quads that follow its shape.").foregroundStyle(.secondary)
            Form {
                TextField("Target faces", value: $settings.targetFaces, format: .number)
                Picker("Faces", selection: $settings.faces) {
                    ForEach(QuadRemeshSettings.Faces.allCases) { Text($0.title).tag($0) }
                }
                LabeledContent("Mirror across") {
                    ForEach(Axis3D.allCases, id: \.self) { axis in
                        Toggle(axis.rawValue.uppercased(), isOn: Binding(
                            get: { settings.symmetry.contains(axis) },
                            set: { if $0 { settings.symmetry.insert(axis) } else { settings.symmetry.remove(axis) } }
                        )).toggleStyle(.button).accessibilityLabel("Mirror across \(axis.rawValue.uppercased())")
                    }
                }
                LabeledContent("Keep folds above") {
                    Slider(value: $settings.sharpAngleDegrees, in: 0...180, step: 5).accessibilityLabel("Sharp angle")
                    Text("\(Int(settings.sharpAngleDegrees))°").monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                LabeledContent("Follow curvature") {
                    Slider(value: $settings.curvatureAlignment, in: 0...1).accessibilityLabel("Curvature alignment")
                }
                LabeledContent("Density in mask") {
                    Slider(value: $settings.maskStrength, in: 0...1, step: 1.0 / 6).accessibilityLabel("Density in mask")
                    Text(settings.maskStrength == 0 ? "Off" : String(format: "%.2g×", 1 + 3 * settings.maskStrength))
                        .monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                .help("Paint a sculpt mask first. A stronger mask concentrates more of the target faces there.")
                Picker("Flow guide", selection: $guideID) {
                    Text("None").tag(ObjectID?.none)
                    ForEach(guides) { curve in Text(curve.name).tag(Optional(curve.id)) }
                }
                Text("Paint a sculpt mask for finer quads. Draw a curve along the surface to steer nearby edges.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Keep sharp and creased edges", isOn: $settings.keepMarkedEdges)
                Toggle("Keep material borders", isOn: $settings.keepMaterialBorders)
                Toggle("Transfer UV maps", isOn: $settings.transferUVs)
                if canTransfer {
                    Toggle("Transfer rig and shape keys", isOn: $transferRig)
                }
                Picker("Result", selection: $destination) {
                    Text("New object, hide the source").tag(QuadRemeshDestination.newObject)
                    Text("Replace the mesh").tag(QuadRemeshDestination.replace)
                }
            }
            .formStyle(.grouped)
            .frame(height: 470)
            .disabled(progress != nil)
            Text(canTransfer && transferRig
                ? "Rebuilds the rest surface before modifiers and checks the current pose. The new cage follows the original object and its armature. Turn off for a baked copy."
                : destination == .newObject
                ? "Uses the shape with modifiers applied. Materials, vertex colors and masks carry over. UV maps are left unmapped unless you transfer them."
                : "Uses the mesh before modifiers. Materials, vertex colors and masks carry over. UV maps are left unmapped unless you transfer them.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let issue { Text(issue).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if let progress { ProgressView(value: progress).frame(maxWidth: 200).accessibilityLabel("Remeshing") }
                Spacer()
                Button(progress == nil ? "Cancel" : "Stop") {
                    if progress == nil { dismiss() } else { job?.cancel() }
                }.keyboardShortcut(.cancelAction)
                Button("Remesh", action: start).keyboardShortcut(.defaultAction).disabled(progress != nil)
            }
        }
        .padding(20)
        .frame(width: 480)
        .interactiveDismissDisabled(progress != nil)
        .onDisappear { job?.cancel() }
    }
}
