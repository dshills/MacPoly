import AppKit
import PolyJobs
import SwiftUI
import UniformTypeIdentifiers

/// The service owns trust, authorization and execution. Closing this view only stops polling.
struct DistributedPanel: View {
    private struct Worker: Decodable, Identifiable, Equatable {
        let id, host, build, fingerprint: String
        let port: Int
        let backend: DistributedWorkerInfo.Backend?
        var renderer: String { backend == .cudaOptix ? "CUDA / OptiX" : "Metal" }
        var address: String { "\(host) · port \(port)" }
    }
    private struct Workers: Decodable { let workers: [Worker] }
    private struct Job: Decodable {
        let jobID, state, message: String
        let committed, total: Int
    }
    private struct Jobs: Decodable { let jobs: [Job] }
    private struct Checked {
        let file: URL
        let ids: [String]
        let review: DistributedBatch.Review
    }
    private struct Confirmation: Identifiable {
        let id = UUID()
        let title, details, button: String
        let accept: @MainActor () -> Void
    }

    @State private var workers: [Worker] = []
    @State private var selected: Set<String> = []
    @State private var checked: Checked?
    @State private var confirmation: Confirmation?
    @State private var activity: String?
    @State private var notice: String?
    @State private var jobs: [Job] = []
    @State private var queueError: String?
    @State private var updating: Set<String> = []
    @State private var revision = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StudioHint("Choose trusted workers. Check Job contacts them to check compatibility before sending any scene data.")
            Group {
                HStack {
                    Button("Pair Worker…") { choose(pairing: true) }
                    Button("Refresh") { perform("Reading devices…") { try await loadWorkers() } }
                }
                ForEach(workers) { worker in
                    HStack(alignment: .top) {
                        Toggle(worker.id, isOn: Binding(get: { selected.contains(worker.id) }, set: { value in
                            checked = nil
                            if value { selected.insert(worker.id) } else { selected.remove(worker.id) }
                        }))
                        #if DISTRIBUTED_PANEL_TEST
                        .recordControl("worker-" + worker.id)
                        #endif
                        Spacer()
                        Button("Revoke…") { revoke(worker) }
                    }
                    StudioHint("\(worker.address) · \(worker.renderer) · \(worker.build)")
                    DisclosureGroup("Certificate SHA-256") {
                        Text(worker.fingerprint).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                Button("Check Job…") { choose(pairing: false) }
                    .disabled(selected.isEmpty)
                    #if DISTRIBUTED_PANEL_TEST
                    .recordControl("check")
                    #endif
                    .help("Select a saved job.json to review its frames and workers.")
                if let checked { review(checked) }
            }
            .disabled(activity != nil)
            if let activity {
                HStack { ProgressView().controlSize(.mini); Text(activity) }
            }
            if let notice { Text(notice).font(.caption).textSelection(.enabled) }
            Divider()
            Text("Network Queue").font(.headline)
            if let queueError { Text(queueError).font(.caption).textSelection(.enabled) }
            else if jobs.isEmpty { StudioHint("No network jobs yet.") }
            ForEach(jobs, id: \.jobID) { job in row(job) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            do { try await loadWorkers() }
            catch { if !Task.isCancelled { notice = error.localizedDescription } }
        }
        .task(id: revision) { await poll() }
        .sheet(item: $confirmation) { prompt in
            VStack(alignment: .leading, spacing: 14) {
                Text(prompt.title).font(.headline)
                ViewThatFits(in: .vertical) {
                    Text(prompt.details).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    ScrollView { Text(prompt.details).textSelection(.enabled) }
                }.frame(maxHeight: 360)
                HStack {
                    Spacer()
                    Button("Back") { confirmation = nil }.keyboardShortcut(.cancelAction)
                    Button(prompt.button) { confirmation = nil; prompt.accept() }
                }
            }
            .padding(20).frame(width: 390)
        }
    }

    private func review(_ input: Checked) -> some View {
        let plan = input.review
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(plan.generation) · \(plan.frames) frames").bold()
            Text(input.file.path).font(.caption).textSelection(.enabled)
            ForEach(plan.assignment.keys.sorted(), id: \.self) { shot in
                Text("\(shot) → \(plan.assignment[shot] ?? "") · \(plan.backends[shot] == "cudaOptix" ? "CUDA / OptiX" : "Metal")")
            }
            Text("\(plan.assets.count) assets · \(bytes(plan.coldAssetBytes)) to send with empty caches")
            Text("\(bytes(plan.filmBytes)) of raw frames to receive")
            DisclosureGroup("Review ID and Asset Digests") {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        Text(plan.reviewID).bold()
                        ForEach(plan.assets, id: \.self) { Text($0) }
                    }
                    .font(.caption.monospaced()).textSelection(.enabled)
                }.frame(height: 100)
            }
            StudioHint("Workers receive geometry, materials and textures. They may keep data already sent.")
            HStack {
                Button("Queue Job") { dispatch(input) }.buttonStyle(.borderedProminent)
                #if DISTRIBUTED_PANEL_TEST
                .recordControl("submit")
                #endif
                Menu("Allow Once") {
                    Button("MCP…") { grant(input, to: "mcp") }
                    Button("Script…") { grant(input, to: "script") }
                }.fixedSize()
            }
        }
    }

    private func row(_ job: Job) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(job.jobID).font(.caption.monospaced()).textSelection(.enabled)
            ProgressView(value: Double(job.committed), total: Double(max(job.total, 1)))
            Text("\(job.state.capitalized) · \(job.committed) / \(job.total) verified")
            if !job.message.isEmpty { Text(job.message).font(.caption).textSelection(.enabled) }
            HStack {
                if ["queued", "running"].contains(job.state) {
                    Button("Pause") { control(job, "pause") }
                }
                if ["paused", "failed", "waiting", "cancelled"].contains(job.state) {
                    Button("Resume") { control(job, "resume") }
                }
                if ["queued", "running", "paused", "waiting"].contains(job.state) {
                    Button("Cancel…") {
                        confirmation = Confirmation(title: "Cancel network job?", details: job.jobID,
                                                    button: "Cancel Job") { control(job, "cancel") }
                    }
                }
            }.disabled(updating.contains(job.jobID))
        }
    }

    private let pickFile: @MainActor (Bool) -> URL?

    init(pickFile: @escaping @MainActor (Bool) -> URL? = DistributedPanel.open) {
        self.pickFile = pickFile
    }

    private static func open(pairing: Bool) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = pairing ? "Choose a trusted pair.json from the worker owner." : "Choose the saved job.json."
        panel.prompt = pairing ? "Review Worker" : "Check Job"
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func choose(pairing: Bool) {
        guard let file = pickFile(pairing) else { return }
        checked = nil
        if pairing {
            perform("Reading worker…") {
                let data = try await call("render_workers", "previewPair", ["path": file.path])
                let worker = try JSONDecoder().decode(Worker.self, from: data)
                confirmation = Confirmation(title: "Trust \(worker.id)?", details: """
                    \(worker.address)
                    \(worker.renderer) · \(worker.build)

                    Check this certificate fingerprint (DER SHA-256) directly with the owner before pairing.

                    \(worker.fingerprint)

                    Pairing alone does not authorize sending a job.
                    """, button: "Trust and Pair") {
                    perform("Pairing…") {
                        _ = try await call("render_workers", "pair", ["path": file.path, "fingerprint": worker.fingerprint])
                        try await loadWorkers()
                    }
                }
            }
        } else {
            let ids = selected.sorted()
            perform("Checking job…") {
                let data = try await call("render_dispatch", "check", ["path": file.path, "workerIDs": ids])
                let review = try JSONDecoder().decode(DistributedBatch.Review.self, from: data)
                checked = Checked(file: file, ids: ids, review: review)
            }
        }
    }

    private func revoke(_ worker: Worker) {
        confirmation = Confirmation(title: "Revoke \(worker.id)?",
            details: "\(worker.address)\n\nThe worker may keep data it has already received.", button: "Revoke") {
            checked = nil
            perform("Revoking…") {
                _ = try await call("render_workers", "revoke", ["workerID": worker.id])
                try await loadWorkers()
            }
        }
    }

    private func grant(_ input: Checked, to audience: String) {
        let client = audience == "mcp" ? "MCP" : "scripts"
        confirmation = Confirmation(title: "Allow \(client) to submit once?", details: """
            \(input.file.path)

            This permits one submission of \(input.review.generation) to \(input.ids.joined(separator: ", ")) using the reviewed assignments. Permission expires in 10 minutes.
            """, button: "Allow Once") { dispatch(input, audience: audience) }
    }

    private func dispatch(_ input: Checked, audience: String? = nil) {
        checked = nil
        perform("Authorizing job…") {
            var arguments: [String: Any] = ["path": input.file.path, "workerIDs": input.ids, "reviewID": input.review.reviewID]
            if let audience { arguments["audience"] = audience }
            _ = try await call("render_dispatch", audience == nil ? "submit" : "grant", arguments)
            if let audience {
                let client = audience == "mcp" ? "MCP" : "script"
                notice = """
                    Allowed one \(client) submission for 10 minutes.
                    Workers in order — \(input.ids.joined(separator: ", "))
                    Review ID — \(input.review.reviewID)
                    """
            }
            revision += 1
        }
    }

    private func control(_ job: Job, _ action: String) {
        guard updating.insert(job.jobID).inserted else { return }
        Task {
            defer { updating.remove(job.jobID) }
            do {
                _ = try await call("render_jobs", action, ["jobID": job.jobID])
                revision += 1
            } catch { notice = error.localizedDescription }
        }
    }

    private func perform(_ label: String, _ operation: @escaping @MainActor () async throws -> Void) {
        activity = label
        notice = nil
        Task {
            defer { activity = nil }
            do { try await operation() }
            catch { notice = error.localizedDescription }
        }
    }

    private func loadWorkers() async throws {
        let data = try await call("render_workers", "list")
        try Task.checkCancellation()
        let list = try JSONDecoder().decode(Workers.self, from: data).workers.sorted { $0.id < $1.id }
        if workers != list {
            checked = nil
            selected = selected.intersection(list.filter { workers.contains($0) }.map(\.id))
            workers = list
        }
    }

    private func poll() async {
        while !Task.isCancelled {
            do {
                let data = try await call("render_jobs", "list")
                try Task.checkCancellation()
                jobs = try JSONDecoder().decode(Jobs.self, from: data).jobs
                queueError = nil
            } catch {
                if Task.isCancelled { return }
                queueError = error.localizedDescription
            }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
        }
    }

    private func call(_ tool: String, _ action: String, _ arguments: [String: Any] = [:]) async throws -> Data {
        var fields = arguments
        if tool == "render_dispatch", let ids = fields["workerIDs"] as? [String] {
            fields["mode"] = ids.count == 1 ? "single" : "pool"
            let backends = Set(workers.filter { ids.contains($0.id) }.map { $0.backend ?? .metal })
            fields["backend"] = backends.count > 1 ? "mixed" : backends.first?.rawValue
        }
        fields["action"] = action
        let data = try JSONSerialization.data(withJSONObject: fields)
        return try await DistributedStudio.call(tool: tool, arguments: data, client: .native)
    }

    private func bytes(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }
}
