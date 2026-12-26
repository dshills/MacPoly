import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The optional VeyraCore helper is part of the signed app. A reference
/// picture, document or prompt can never select another executable.
@MainActor @Observable
final class VeyraDraft {
    struct Request: Codable, Sendable {
        let name: String
        let prompt: String
        let seed: String
        var turnaround: Bool? = nil
    }

    enum Style: String, CaseIterable {
        case original = "As written", photo = "Photograph", ink = "Illustration", anime = "Anime"
        var instruction: String {
            switch self {
            case .original: ""
            case .photo: "Photorealistic studio portrait, natural skin, cinematic photographic lighting. "
            case .ink: "Painterly fantasy illustration with crisp ink contours and textured fabric. "
            case .anime: "Expressive anime character design with detailed linework and cel shading. "
            }
        }
    }
    private struct Storage: Decodable {
        struct Location: Decodable { let path: String }
        let location: Location
    }
    private static let helper = Bundle.main.bundleURL.appending(path: "Contents/Helpers/macpoly-veyra")
    static var available: Bool { FileManager.default.isExecutableFile(atPath: helper.path) }
    static let alice: Request? = {
        guard let file = Bundle.main.url(forResource: "Alice", withExtension: "json"),
              let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode([Request].self, from: data).first
    }()

    var text = ""
    var style = Style.original
    var turnaround = false
    var seed = String(Int.random(in: 1...999999))
    var app: URL?
    var model: URL?
    var running = false
    private(set) var folder: URL?
    private var worker: Process?
    private var cancelled = false
    private static let appKey = "VeyraReferenceApp"
    private static let modelKey = "VeyraReferenceModel"

    init() {
        let prefs = UserPreferences.shared.defaults
        let env = ProcessInfo.processInfo.environment
        if let path = env["VEYRA_RESOURCES"] {
            app = URL(fileURLWithPath: path).deletingLastPathComponent().deletingLastPathComponent()
        } else {
            app = prefs.url(forKey: Self.appKey) ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "studio.veyra.app")
        }
        let location = URL.applicationSupportDirectory.appending(path: "Veyra/Model Storage.json")
        if let path = env["MACPOLY_VEYRA_MODEL"] {
            model = URL(fileURLWithPath: path)
        } else if let picked = prefs.url(forKey: Self.modelKey) {
            model = picked
        } else if let raw = try? Data(contentsOf: location), let root = try? JSONDecoder().decode(Storage.self, from: raw) {
            model = URL(fileURLWithPath: root.location.path).appending(path: "FLUX.2 klein 4B")
        }
    }

    func choose(app pickingApp: Bool) {
        let panel = NSOpenPanel()
        panel.title = pickingApp ? "Choose Veyra.app" : "Choose the FLUX.2 klein 4B model folder"
        panel.canChooseDirectories = !pickingApp
        panel.canChooseFiles = pickingApp
        if pickingApp { panel.allowedContentTypes = [.applicationBundle] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if pickingApp { app = url } else { model = url }
        UserPreferences.shared.defaults.set(url, forKey: pickingApp ? Self.appKey : Self.modelKey)
    }

    func useAlice() {
        guard let example = Self.alice else { return }
        text = example.prompt
        seed = example.seed
        style = .original
        turnaround = false
    }

    var isAlice: Bool { text == Self.alice?.prompt }
    var problem: String? {
        guard Self.available else { return "This build needs the Veyra helper. You can still fit a saved picture." }
        guard let app, Bundle(url: app)?.bundleIdentifier == "studio.veyra.app",
              FileManager.default.fileExists(atPath: app.appending(path: "Contents/Resources/flux-worker.py").path) else {
            return "Choose a copy of Veyra with the local FLUX runtime."
        }
        guard let model, FileManager.default.fileExists(atPath: model.path) else {
            return "Choose the local FLUX.2 klein 4B model folder."
        }
        guard UInt32(seed) != nil else { return "Use a whole seed from 0 to 4294967295." }
        return nil
    }

    func cancel() {
        cancelled = true
        if let worker, worker.isRunning { worker.terminate() }
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    func generate() async throws -> URL {
        let description = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let app, let model, problem == nil, !description.isEmpty, worker == nil else {
            throw Failure(problem ?? "Describe a character first.")
        }
        try Task.checkCancellation()
        cancelled = false
        let root = ProcessInfo.processInfo.environment["MACPOLY_VEYRA_OUTPUT_ROOT"].map { URL(fileURLWithPath: $0) }
            ?? URL.applicationSupportDirectory.appending(path: "MacPoly/Veyra")
        let attempt = root.appending(path: UUID().uuidString)
        let output = attempt.appending(path: "Artwork")
        let input = attempt.appending(path: "Request.json")
        let framing = "Full-length single adult character facing forward with both hands and feet visible, standing on a plain light background, generous margins, no text. "
        let sheet = "Character turnaround model sheet showing exactly four full length views of the very same adult standing in a relaxed neutral pose. Four evenly spaced columns side by side from left to right: front view facing viewer, side profile, back view, three-quarter view. Same outfit, hairstyle, body proportions and colors in each view. Separate figures with visible hands and boots aligned on a common baseline, all the same height. Plain white background, no lines, no text, no shadows. "
        let prompt = style.instruction + (turnaround ? sheet : (isAlice ? "" : framing)) + description
        try FileManager.default.createDirectory(at: attempt, withIntermediateDirectories: true)
        folder = attempt
        try JSONEncoder().encode([Request(name: "Stand", prompt: prompt, seed: seed, turnaround: turnaround)]).write(to: input, options: .withoutOverwriting)
        let process = Process()
        process.executableURL = Self.helper
        process.arguments = [app.appending(path: "Contents/Resources").path, output.path, model.path, input.path]
        var env = ProcessInfo.processInfo.environment
        env["HF_HUB_OFFLINE"] = "1"
        env["TRANSFORMERS_OFFLINE"] = "1"
        process.environment = env
        let log = attempt.appending(path: "Generation.log")
        try Data().write(to: log, options: .withoutOverwriting)
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close(); worker = nil }
        process.standardError = handle
        process.standardOutput = handle
        worker = process
        try process.run()
        do {
            while process.isRunning { try await Task.sleep(for: .milliseconds(150)) }
            try Task.checkCancellation()
        } catch {
            if !cancelled { cancel() }
            throw error
        }
        if cancelled { throw CancellationError() }
        let png = output.appending(path: "Stand.png")
        guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: png.path) else {
            throw Failure("Veyra couldn’t finish this picture. Check the local model and Generation.log in the artwork folder.")
        }
        return png
    }
}

struct VeyraPrompt: View {
    let editor: DocumentEditorState
    let session: FigureReferenceSession
    @Bindable var draft: VeyraDraft
    @Environment(\.studioColors) private var colors
    @State private var launch: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.artframe").font(.largeTitle).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Character from Veyra").font(.title2.weight(.semibold))
                    Text("Create a picture on this Mac, then preview a pose or walk before adding the rig.").foregroundStyle(.secondary)
                }
            }
            Group {
                HStack {
                    Text("Describe your character").font(.headline)
                    Spacer()
                    if VeyraDraft.alice != nil {
                        Button("Try Alice", systemImage: "sparkles") { draft.useAlice() }
                    }
                }
                Toggle("Four-view turnaround · front, side, back and turn", isOn: $draft.turnaround)
                    .help("Make one landscape sheet and use its silhouettes to refine the fitted body.")
                TextEditor(text: $draft.text).font(.body).lineSpacing(3)
                    .scrollContentBackground(.hidden).padding(10).frame(height: 142)
                    .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .topLeading) {
                        if draft.text.isEmpty {
                            Text("A mountain guide in a weathered red parka, with copper curls and olive hiking boots…")
                                .padding(15).foregroundStyle(.secondary).allowsHitTesting(false)
                        }
                    }.accessibilityLabel("Character description")
                HStack {
                    Picker("Style", selection: $draft.style) {
                        ForEach(VeyraDraft.Style.allCases, id: \.self) { Text($0.rawValue) }
                    }.pickerStyle(.segmented)
                    TextField("Seed", text: $draft.seed).frame(width: 130)
                    Button("New seed", systemImage: "dice") { draft.seed = String(Int.random(in: 1...999999)) }.labelStyle(.iconOnly)
                }
                HStack {
                    Button(draft.app?.lastPathComponent ?? "Choose Veyra…") { draft.choose(app: true) }
                    Button(draft.model?.lastPathComponent ?? "Choose model…") { draft.choose(app: false) }
                    Spacer()
                    if let url = draft.folder { Button("Show artwork") { NSWorkspace.shared.open(url) } }
                }
            }.disabled(draft.running)
            if let message = session.error ?? draft.problem {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Each attempt keeps its own picture, prompt and Veyra project.").foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                if draft.running {
                    ProgressView().controlSize(.small)
                    Text("Creating and fitting locally…")
                }
                Spacer()
                Button(draft.running ? "Stop" : "Cancel") {
                    if draft.running { draft.cancel(); launch?.cancel() } else { editor.figureReference = nil }
                }.keyboardShortcut(.cancelAction)
                Button("Create & Fit") {
                    launch = Task { await session.generate() }
                }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(draft.running || draft.problem != nil || draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("macpoly.veyra.create")
            }
        }.padding(24).frame(width: 700).background(colors.window)
            .interactiveDismissDisabled(draft.running)
            .onDisappear { if draft.running { draft.cancel(); launch?.cancel() } }
    }
}
