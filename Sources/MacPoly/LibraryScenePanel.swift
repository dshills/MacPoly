import PolyCore
import PolyJobs
import SwiftUI

struct LibraryScenePanel: View {
    let editor: DocumentEditorState
    let chrome: StudioChrome
    let providers: [any OnlineAssetProvider]
    @State var license: OnlineLicenseFilter
    @State var prompt: String
    @State private var preview: AssetDiscovery.Plan?
    @State private var task: Task<Void, Never>?
    @State private var message: String?
    @State private var fraction: Double?
    @State private var camera = true
    @State private var previous: String?
    @Environment(\.dismiss) private var dismiss

    private static let sample = "Scandinavian living room with oak flooring, a cream sofa, two plants, a reading lamp and soft afternoon lighting"
    private var input: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Plan a Scene").font(.title2.bold())
                Spacer()
                Picker("License", selection: $license) {
                    ForEach(OnlineLicenseFilter.allCases, id: \.self) { Text($0.label).tag($0) }
                }.labelsHidden().frame(width: 165).disabled(task != nil)
            }
            Text("Describe props, a floor and lighting in English. Planning searches all local catalogs on this Mac.")
                .foregroundStyle(.secondary)
            TextField("Two chairs, a lamp, wood flooring and an evening sky", text: $prompt, axis: .vertical)
                .lineLimit(2...4).textFieldStyle(.roundedBorder).disabled(task != nil)
            HStack {
                Button("Try Living Room") { prompt = Self.sample; previous = nil }
                if SceneBrief.available {
                    Button("Suggest Props", systemImage: "sparkles") { run(.suggest) }
                        .help("Use Apple Intelligence on this Mac to turn your idea into an editable list.")
                        .disabled(input.isEmpty || input.count > 1600)
                }
                if let previous {
                    Button("Restore Text") { prompt = previous; self.previous = nil }
                }
                Spacer()
                Button("Preview Plan") { run(.plan) }.disabled(input.isEmpty || input.count > 1600)
            }.disabled(task != nil)
            Divider()
            if let preview { review(preview) }
            else {
                ContentUnavailableView("Review before building", systemImage: "square.3.layers.3d",
                                       description: Text("Check the matches, quantities and licenses here. Previewing a plan downloads no assets."))
            }
            if input.count > 1600 { Text("Use up to 1,600 characters.").foregroundStyle(.secondary) }
            if let fraction { ProgressView(value: fraction) }
            if let message { Text(message).lineLimit(3).help(message).textSelection(.enabled) }
            HStack {
                if task != nil {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { task?.cancel() }
                } else {
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                Spacer()
                Button("Download & Build") { run(.build) }.buttonStyle(.borderedProminent)
                    .disabled(task != nil || preview?.items.isEmpty != false)
            }
        }
        .padding(18).frame(width: 620, height: 530)
        .onChange(of: prompt) { _, _ in changed() }
        .onChange(of: license) { _, _ in changed() }
        .interactiveDismissDisabled(task != nil)
        .onDisappear { task?.cancel() }
    }

    @ViewBuilder private func review(_ plan: AssetDiscovery.Plan) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(plan.items.enumerated()), id: \.offset) { index, item in
                    let asset = item.asset
                    HStack(spacing: 8) {
                        Image(systemName: asset.kind == .environment ? "sun.max" : asset.kind == .material ? "square.grid.3x3" : "cube")
                            .frame(width: 18).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Link(asset.name, destination: asset.source).lineLimit(1)
                            Text("\(item.providerID) · \(asset.author)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if plan.placements.indices.contains(index) {
                            let pos = plan.placements[index].position
                            Text("X \(pos.x.formatted(.number.precision(.fractionLength(1))))   Z \(pos.z.formatted(.number.precision(.fractionLength(1)))) m")
                                .monospacedDigit().font(.caption)
                        }
                        Link(asset.license, destination: asset.licenseURL).frame(width: 80, alignment: .trailing)
                    }.help(asset.credit)
                }
                if !plan.omissions.isEmpty {
                    Text("Unmatched requests · " + plan.omissions.joined(separator: ", ")).bold().textSelection(.enabled)
                }
                if !plan.notes.isEmpty { Text(plan.notes.joined(separator: "\n")).foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
        }
        if !plan.placements.isEmpty {
            Toggle("Add a camera and make it active", isOn: $camera).disabled(task != nil)
        }
        Text("Adds to this scene at the origin. A proposed sky replaces current environment lighting. Up to 512 MiB of new downloads, using 1K where available. Undo removes the whole edit.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func changed() {
        preview = nil
        message = nil
    }

    private enum Action { case suggest, plan, build }

    private func run(_ action: Action) {
        guard task == nil else { return }
        let text = input, filter = license, list = providers
        message = nil
        task = Task { @MainActor in
            defer { task = nil; fraction = nil }
            do {
                switch action {
                case .suggest:
                    let suggestion = try await SceneBrief.suggest(text)
                    try Task.checkCancellation()
                    previous = text
                    prompt = suggestion
                case .plan:
                    let candidate = await Task.detached(priority: .userInitiated) {
                        AssetDiscovery(providers: list).plan(text, license: filter)
                    }.value
                    try Task.checkCancellation()
                    preview = candidate
                case .build:
                    guard let preview, !editor.hasActivePreview else { throw LibraryError("Finish the active edit first.") }
                    let start = editor.snapshot
                    message = "Checking downloads…"
                    fraction = 0
                    let edit = try await AssetSceneAssembly.prepare(preview, into: start, providers: list, download: true, frame: camera) { name, value in
                        Task { @MainActor in
                            guard let fraction, value >= fraction else { return }
                            self.fraction = value
                            message = "Preparing \(name)…"
                        }
                    }
                    try Task.checkCancellation()
                    guard !editor.hasActivePreview, editor.snapshot.documentID == start.documentID, editor.snapshot.revision == start.revision else {
                        throw LibraryError("The scene changed. Review it before building again.")
                    }
                    guard editor.commit(edit.command) else { throw LibraryError("MacPoly couldn’t apply this layout.") }
                    editor.statusBannerMessage = (["Built scene from \(preview.items.count) library entries."] + edit.notes).joined(separator: " ")
                    dismiss()
                    chrome.panel = nil
                }
            } catch {
                message = Task.isCancelled ? "Cancelled. The scene is unchanged." : error.localizedDescription
            }
        }
    }
}
