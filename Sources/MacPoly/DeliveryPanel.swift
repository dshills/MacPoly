import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyJobs
import PolyMetal
import PolyStorage

@MainActor @Observable
final class DeliveryQueue {
    struct Entry: Identifiable {
        let id = UUID()
        let file: URL
        let token = RenderCancellationToken()
        var progress = "Queued"
        var finished = false
        var destination: URL?
        let resetNotice: GraphicsResetNotice
    }
    private let worker = DispatchQueue(label: "com.macpoly.delivery", qos: .userInitiated)
    private(set) var jobs: [Entry] = []
    var active: Bool { jobs.contains { !$0.finished } }
    func cancelAll() { for job in jobs where !job.finished { job.token.cancel() } }
    func clear() { jobs.removeAll { $0.finished } }

    func enqueue(_ file: URL, resume: Bool) throws {
        let plan = try DeliveryPlan.load(file)
        try plan.validate()
        let job = Entry(file: file, resetNotice: GraphicsResetNotice())
        jobs.append(job)
        let id = job.id
        let token = job.token
        let listener = job.resetNotice.begin()
        worker.async {
            do {
                guard !token.isCancelled else { throw CancellationError() }
                let result = try GraphicsResetReport.listening(listener) {
                    try DeliveryRunner.run(plan, root: file.deletingLastPathComponent(), resume: resume,
                        backend: MetalFrameRenderBackend(), cancellation: token, progress: { task, done, total, reused in
                            DispatchQueue.main.async {
                                self.update(id, "\(task) · \(done) / \(total)" + (reused ? " · verified" : ""))
                            }
                        })
                }
                DispatchQueue.main.async {
                    self.update(id, "Complete · \(result.frames) frames · \(result.reused) reused",
                                done: true, destination: URL(fileURLWithPath: result.generation))
                }
            } catch {
                let reason = token.isCancelled ? "Cancelled" : error.localizedDescription
                DispatchQueue.main.async { self.update(id, reason, done: true) }
            }
        }
    }

    private func update(_ id: UUID, _ message: String, done: Bool = false, destination: URL? = nil) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index].progress = message
        jobs[index].finished = done
        if done { jobs[index].resetNotice.end() }
        jobs[index].destination = destination
    }
}

struct DeliveryPanel: View {
    let queue: DeliveryQueue
    let editor: DocumentEditorState
    @State private var message: String?
    @State private var shots = [DeliveryShot]()
    @State private var generation = "Review-01"
    @State private var filename = "{shot}-{frame}"
    @State private var start = 0
    @State private var end = 47
    @State private var numerator = 24
    @State private var denominator = 1
    @State private var movie = MovieOutputFormat.pngSequence
    @State private var exr = false
    @State private var passes = false
    @State private var includeDrawing = false
    @State private var cutFrame = 24

    var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                StudioHint("Collect shots in a list and render them all, here or on another Mac.")
                DisclosureGroup("Make a Shot List") {
                    VStack(alignment: .leading) {
                        StudioHint("A shot remembers the scene, camera and animation in use now. Saving the list also saves a copy of the project.")
                        TextField("Version", text: $generation).help("Name of the output folder")
                        TextField("File names", text: $filename).help("{shot} and {frame} are filled in for you")
                        HStack {
                            TextField("Start", value: $start, format: .number)
                            TextField("End", value: $end, format: .number)
                        }
                        HStack {
                            TextField("FPS", value: $numerator, format: .number)
                            Text("/")
                            TextField("Denominator", value: $denominator, format: .number).labelsHidden()
                        }
                        if editor.snapshot.drawing != nil {
                            Toggle("Include the drawing", isOn: $includeDrawing)
                        }
                        Toggle("EXR files for compositing", isOn: $exr)
                        if exr {
                            Toggle("Include separate layers", isOn: $passes)
                        } else {
                            Picker("Movie", selection: $movie) {
                                ForEach(MovieOutputFormat.allCases, id: \.self) { Text($0.displayName).tag($0) }
                            }
                        }
                        HStack {
                            Button("Add Shot") { addShot() }
                            Button("Remove Last") { _ = shots.popLast() }.disabled(shots.isEmpty)
                        }
                        ForEach(shots, id: \.name) { shot in
                            Text("\(shot.name) · \(shot.start)…\(shot.end) · \(shot.cuts?.count ?? 0) cuts")
                                .font(.caption)
                        }
                        if !shots.isEmpty {
                            HStack {
                                TextField("Frame", value: $cutFrame, format: .number)
                                Button("Switch Camera Here") { addCut() }
                            }
                            Button("Save Shot List…") { save() }
                        }
                    }
                }
                HStack {
                    Button("Render a List…") { open(resume: false) }
                    Button("Continue…") { open(resume: true) }
                    Button("Clear") { queue.clear() }.disabled(queue.jobs.isEmpty)
                }
                ForEach(queue.jobs) { job in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(job.file.deletingLastPathComponent().lastPathComponent).font(.caption.bold())
                            Text(job.progress).font(.caption).textSelection(.enabled)
                            GraphicsResetLine(notice: job.resetNotice, size: 10.5)
                        }
                        Spacer()
                        if let destination = job.destination {
                            Button("Show") { NSWorkspace.shared.open(destination) }
                        } else if job.finished {
                            Button("Retry") { submit(job.file, resume: true) }
                        } else {
                            Button("Cancel") { job.token.cancel() }
                        }
                    }
                }
                if let message { Text(message).font(.caption).textSelection(.enabled) }
                DisclosureGroup("Compare Two Results") {
                    HStack(alignment: .top) {
                        DeliverySlot(title: "A")
                        DeliverySlot(title: "B")
                    }
                }
            }
            .controlSize(.small)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func addShot() {
        let source = editor.snapshot
        let scene = source.sceneLayout?.activeScene
        shots.append(.init(name: "Shot-\(shots.count + 1)", start: start, end: end, scene: scene?.id,
            layer: scene?.activeLayerID, clip: source.renderSettings.activeClipID,
            camera: source.cameraCuts(clipID: source.renderSettings.activeClipID).isEmpty ? source.renderSettings.activeCameraID : nil, image: exr ? .exr : .png,
            passes: exr && passes, movie: exr || movie == .pngSequence ? nil : movie,
            includeDrawing: includeDrawing && source.drawing != nil))
    }

    private func addCut() {
        guard let camera = editor.snapshot.renderSettings.activeCameraID, var shot = shots.last,
              cutFrame >= shot.start, cutFrame <= shot.end else {
            message = "Select a camera and a frame in the last shot."
            return
        }
        let cuts = (shot.cuts ?? []).filter { $0.frame != cutFrame }
        shot.cuts = (cuts + [DeliveryCut(frame: cutFrame, camera: camera)]).sorted { $0.frame < $1.frame }
        shots[shots.count - 1] = shot
    }

    private func save() {
        do {
            let snapshot = editor.snapshot
            let settings = snapshot.renderSettings
            let plan = DeliveryPlan(package: "Source.macpoly", generation: generation, width: settings.width,
                height: settings.height, shots: shots, rate: try RationalRate(numerator, denominator),
                transparent: settings.transparentBackground, samples: settings.samplesPerPixel, filename: filename)
            try plan.validate()
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.prompt = "Create Job Here"
            guard panel.runModal() == .OK, let parent = panel.url else { return }
            let folder = parent.appendingPathComponent("\(generation)-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let file = folder.appendingPathComponent("job.json")
            message = "Saving the shot list…"
            Task {
                do {
                    try await Task.detached(priority: .userInitiated) {
                        _ = try PackageWriter().write(snapshot: snapshot, to: folder.appendingPathComponent(plan.package))
                        let encoder = JSONEncoder()
                        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                        try encoder.encode(plan).write(to: file, options: .atomic)
                    }.value
                    message = "Saved \(file.path)"
                    NSWorkspace.shared.activateFileViewerSelecting([file])
                } catch { message = error.localizedDescription }
            }
        } catch { message = error.localizedDescription }
    }

    private func open(resume: Bool) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let file = panel.url else { return }
        submit(file, resume: resume)
    }

    private func submit(_ file: URL, resume: Bool) {
        do { try queue.enqueue(file, resume: resume); message = nil }
        catch { message = error.localizedDescription }
    }
}

private struct DeliverySlot: View {
    let title: String
    @State private var source: URL?
    @State private var planes: [String] = []
    @State private var selected = ""
    @State private var image: NSImage?
    @State private var caption = ""
    var body: some View {
        VStack(alignment: .leading) {
            Button("Load \(title)…") {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.png, UTType(filenameExtension: "exr") ?? .image]
                guard panel.runModal() == .OK, let file = panel.url else { return }
                source = file
                selected = ""
                planes = []
            }
            if !planes.isEmpty {
                Picker("Pass", selection: $selected) {
                    Text("Combined").tag("")
                    ForEach(planes, id: \.self) { Text($0).tag($0) }
                }.labelsHidden()
            }
            if let image { Image(nsImage: image).resizable().scaledToFit() }
            Text(caption).font(.caption2).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity)
        .task(id: [source?.path ?? "", selected]) {
            guard let source else { return }
            let channel = selected
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try Self.preview(source, channel: channel)
                }.value
                guard !Task.isCancelled else { return }
                image = NSImage(data: result.0)
                if channel.isEmpty { planes = result.1 }
                caption = source.lastPathComponent + result.2
            } catch {
                guard !Task.isCancelled else { return }
                image = nil
                caption = error.localizedDescription
            }
        }
    }

    private nonisolated static func preview(_ file: URL, channel: String) throws -> (Data, [String], String) {
        if file.pathExtension.lowercased() == "png" { return (try Data(contentsOf: file), [], "") }
        let film = try EXRFilmReader.read(from: file, channels: channel.isEmpty ? nil : [channel])
        if channel.isEmpty { return (try CompositeIO.png(film), film.channels.keys.sorted(), "") }
        guard let plane = film.channels[channel] else { throw DeliveryError("Missing EXR channel.") }
        let pixels: [Double]
        switch plane {
        case .float(let values): pixels = values.map(Double.init)
        case .half(let values): pixels = values.map(Double.init)
        case .uint(let values): pixels = values.map(Double.init)
        }
        let finite = pixels.lazy.filter(\.isFinite)
        let lo = finite.min() ?? 0
        let hi = finite.max() ?? 0
        var rgba = [UInt8]()
        rgba.reserveCapacity(pixels.count * 4)
        for value in pixels {
            let normalized = hi == lo ? value : (value - lo) / (hi - lo)
            let v = UInt8(clamping: Int(min(1, max(0, normalized.isFinite ? normalized : 0)) * 255))
            rgba.append(contentsOf: [v, v, v, 255])
        }
        let data = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: rgba, width: film.width, height: film.height,
                                                        transparentBackground: false)
        return (data, [], String(format: " · %.4g … %.4g", lo, hi))
    }
}
