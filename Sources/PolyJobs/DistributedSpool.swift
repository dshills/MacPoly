import Darwin
import Foundation

/// Durable per-user submission records. The private spool is shared by the app,
/// automation hosts and short-lived helpers. Only the helper runs the batch.
/// Client permissions are checked by the host before revealing or changing jobs.
public enum DistributedSpool {
    public struct Job: Codable, Sendable {
        public let jobID, state, message: String
        public let committed, total: Int
        public let audience, path: String
    }

    private enum State: String, Codable {
        case queued, running, pausing, paused, cancelling, cancelled, waiting, failed, complete
    }

    private struct Request: Codable, Equatable, Sendable {
        let file: URL
        let pairs: [URL]
        let approved, submissionID, audience, generation, fingerprint: String
        let total: Int

        var output: URL { file.deletingLastPathComponent().appendingPathComponent(generation) }
        var journal: URL { file.deletingLastPathComponent().appendingPathComponent(".\(generation).distributed") }

        func verify() throws {
            guard try fingerprint == DistributedSpool.fingerprint(file, pairs) else {
                throw DistributedError("REVIEW_CHANGED: the job or its pairing has changed.")
            }
        }
    }

    private struct Record: Codable, Sendable {
        let id: String
        let request: Request
        var state = State.queued
        var queued = Date()
        var message = ""
        var committed = 0
        var helper: pid_t = 0
        var revoked = false
        var began = false

        var job: Job {
            Job(jobID: id, state: state.rawValue, message: message, committed: committed,
                total: request.total, audience: request.audience, path: request.file.path)
        }

        mutating func stop(_ state: State, _ message: String = "") {
            self.state = state
            self.message = String(message.prefix(1024))
            helper = 0
        }

        mutating func cancel() {
            switch state {
            case .complete: break
            case .running, .pausing, .cancelling: state = .cancelling
            default: stop(.cancelled)
            }
        }
    }

    private static func valid(_ id: String) -> Bool {
        id.utf8.count == 64 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func path(_ url: URL) throws -> URL {
        guard url.isFileURL, url.path.hasPrefix("/"), !url.path.utf8.contains(0),
              url.path.utf8.count <= 4096, url.host == nil || url.host == "" || url.host == "localhost" else {
            throw DistributedError("Use a local file path.")
        }
        return url.standardizedFileURL
    }

    private static func fingerprint(_ file: URL, _ pairs: [URL]) throws -> String {
        try DeliveryFiles.identity(([file] + pairs).map(DeliveryFiles.digest))
    }

    /// One lock for short read-modify-write operations. The helper never holds
    /// this lock during peer I/O, scene evaluation, rendering or movie encoding.
    private struct Store: Sendable {
        // Serialize same-process callers before entering Darwin's cross-process
        // lock. Creating a helper can also involve Foundation worker threads.
        private static let local = NSLock()
        let directory: URL

        init(_ root: URL) throws {
            directory = try path(root)
            try FileManager.default.createDirectory(at: directory.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard mkdir(directory.path, 0o700) == 0 || errno == EEXIST else {
                throw DistributedError("Cannot create the private render spool.")
            }
        }

        func locked<T>(_ work: () throws -> T) throws -> T {
            Self.local.lock()
            defer { Self.local.unlock() }
            let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw DistributedError("Invalid render spool.") }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else {
                throw DistributedError("Render jobs need a private folder owned by this user.")
            }
            while flock(fd, LOCK_EX) != 0 {
                if errno != EINTR { throw DistributedError("Cannot lock the render spool (errno \(errno)).") }
            }
            return try work()
        }

        func url(_ id: String) throws -> URL {
            guard valid(id) else { throw DistributedError("Invalid job ID.") }
            return directory.appendingPathComponent(id + ".json")
        }

        func save(_ item: Record) throws {
            try DeliveryFiles.write(item, at: url(item.id))
        }

        func load(_ id: String) throws -> Record {
            var item = try DeliveryFiles.decode(Record.self, at: url(id), limit: 1 << 20)
            guard item.id == id, item.id == (try DeliveryFiles.identity([item.request.audience, item.request.submissionID])),
                  valid(item.request.approved), DeliveryPlan.safeName(item.request.generation),
                  (1...100_000).contains(item.request.total), (0...item.request.total).contains(item.committed) else {
                throw DistributedError("Invalid render job record.")
            }
            // A helper may be interrupted between any two receipts. Never dispatch
            // automatically on its behalf. Resume rechecks the generation journal.
            if item.helper > 0 && kill(item.helper, 0) != 0 && errno == ESRCH {
                if item.state == .cancelling { item.stop(.cancelled) }
                else { item.stop(.paused, "Helper stopped. Resume to verify saved work.") }
                try save(item)
            }
            return item
        }

        func records() throws -> [Record] {
            try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" && valid($0.deletingPathExtension().lastPathComponent) }
                .map { try load($0.deletingPathExtension().lastPathComponent) }
                .sorted { ($0.queued, $0.id) < ($1.queued, $1.id) }
        }

        func launch(_ record: Record, cli: URL) throws -> Job {
            var item = record
            let process = Process()
            process.executableURL = try path(cli)
            process.arguments = ["distributed", "serve", item.id]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            item.queued = Date()
            item.state = .queued
            item.message = ""
            // serve() takes the registry lock before inspecting its record. If
            // publication fails the newly launched helper cannot claim the job.
            try process.run()
            item.helper = process.processIdentifier
            try save(item)
            return item.job
        }
    }

    public static func submit(root: URL, cli: URL, file: URL, pairs: [URL], approved: String,
                              submissionID: String, audience: String) throws -> Job {
        let file = try path(file), pairs = try pairs.map(path)
        guard [submissionID, audience].allSatisfy({ !$0.isEmpty && $0.utf8.count <= 256 &&
                  $0.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) } }),
              valid(approved), (1...64).contains(pairs.count), Set(pairs).count == pairs.count else {
            throw DistributedError("Invalid render submission.")
        }
        let id = try DeliveryFiles.identity([audience, submissionID])
        let plan = try DeliveryPlan.load(file)
        try plan.validate()
        let count = plan.shots.filter { $0.graph == nil }.reduce(0) { $0 + $1.end - $1.start + 1 }
        guard count > 0 else { throw DistributedError("Choose a source shot.") }
        let request = try Request(file: file, pairs: pairs, approved: approved, submissionID: submissionID,
                                  audience: audience, generation: plan.generation, fingerprint: fingerprint(file, pairs),
                                  total: count)
        let store = try Store(root)
        return try store.locked {
            let records = try store.records()
            if let existing = records.first(where: { $0.id == id }) {
                guard existing.request == request else { throw DistributedError("Conflicting submission ID.") }
                return existing.job
            }
            guard !records.contains(where: { $0.request.output == request.output && !$0.revoked }),
                  try !DeliveryFiles.directory(request.output), try !DeliveryFiles.directory(request.journal) else {
                throw DistributedError("This generation is already reserved. Choose a new name.")
            }
            return try store.launch(Record(id: id, request: request), cli: cli)
        }
    }

    public static func list(root: URL) throws -> [Job] {
        let store = try Store(root)
        return try store.locked { try store.records().map(\.job) }
    }

    public static func control(root: URL, cli: URL, jobID: String, action: String) throws -> Job {
        let store = try Store(root)
        return try store.locked {
            var item = try store.load(jobID)
            switch action {
            case "status": return item.job
            case "pause":
                switch item.state {
                case .queued: item.stop(.paused)
                case .running: item.state = .pausing
                case .pausing, .paused: return item.job
                default: throw DistributedError("Only active jobs can pause.")
                }
            case "cancel": item.cancel()
            case "resume":
                guard !item.revoked else { throw DistributedError("This job's worker authorization was revoked.") }
                if [.queued, .running].contains(item.state) { return item.job }
                guard [.paused, .cancelled, .waiting, .failed].contains(item.state) else {
                    throw DistributedError("This job cannot resume yet.")
                }
                try item.request.verify()
                return try store.launch(item, cli: cli)
            default: throw DistributedError("Unknown job action.")
            }
            try store.save(item)
            return item.job
        }
    }

    public static func revoke(root: URL, cli: URL, pair: URL) throws {
        let store = try Store(root)
        let pair = try path(pair)
        try store.locked {
            for var item in try store.records() where item.request.pairs.contains(pair) && item.state != .complete {
                item.revoked = true
                item.cancel()
                try store.save(item)
            }
        }
    }

    /// One helper per submission, one running batch per spool. The helper's PID
    /// is only a liveness check. Never signal a PID obtained from a job file.
    private struct Helper: Sendable {
        let store: Store
        let id: String
        let cancellation = RenderCancellationToken()
        let pause = RenderCancellationToken()

        func claim() async throws -> Request {
            while true {
                let item: Record = try store.locked {
                    var item = try store.load(id)
                    guard item.state == .queued, item.helper == getpid() else {
                        throw DistributedError("No active submission belongs to this helper.")
                    }
                    let pending = try store.records().filter { $0.helper > 0 }
                    if pending.first?.id == id && pending.allSatisfy({ $0.state == .queued }) {
                        item.state = .running
                        try store.save(item)
                    }
                    return item
                }
                if item.state == .running { return item.request }
                try await Task.sleep(for: .milliseconds(200))
            }
        }

        func update(_ change: (inout Record) throws -> Void) throws {
            try store.locked {
                var item = try store.load(id)
                guard item.helper == getpid() else { throw CancellationError() }
                try change(&item)
                try store.save(item)
            }
        }

        func poll() {
            do {
                let item = try store.locked { try store.load(id) }
                if item.state == .pausing { pause.cancel() }
                if item.helper != getpid() || item.revoked || item.state == .cancelling {
                    cancellation.cancel()
                }
            } catch { cancellation.cancel() }
        }

        func progress(_ restored: Int? = nil, receipt: DistributedQueue.Receipt? = nil) {
            do {
                try update { item in
                    if let restored { item.committed = restored }
                    if let lease = receipt?.lease {
                        item.committed += 1
                        item.message = "Verified \(lease.frame.shot) frame \(lease.frame.frame) on \(lease.workerID)."
                    }
                }
            } catch { cancellation.cancel() }
        }

        func render(_ request: Request, client: DistributedClient) async throws {
            try request.verify()
            var peers = [DistributedBatch.Peer]()
            for url in request.pairs {
                try Task.checkCancellation()
                peers.append(try await client.check(url))
            }
            let batch = try DistributedBatch(file: request.file, peers: peers)
            guard batch.review.reviewID == request.approved else {
                throw DistributedError("REVIEW_CHANGED: check the source and paired devices again.")
            }
            let assignments = Dictionary(uniqueKeysWithValues: zip(peers, request.pairs).map {
                ($0.info.workerID, ($0, $1))
            })
            let resume = try DeliveryFiles.directory(request.journal)
            try update { item in
                guard !item.revoked && item.state == .running else { throw CancellationError() }
                guard item.began || !resume else { throw DistributedError("Another job has this generation.") }
                item.began = true
            }
            _ = try await batch.run(approved: request.approved, resume: resume, cancellation: cancellation,
                                    paused: { poll(); return pause.isCancelled },
                                    restored: { progress($0) },
                                    progress: { progress(receipt: $0) }) { lease, package, heartbeat in
                guard let (peer, config) = assignments[lease.workerID] else {
                    throw DistributedError("Worker no longer paired.")
                }
                poll()
                try Task.checkCancellation()
                guard !cancellation.isCancelled else { throw CancellationError() }
                return try await client.render(lease, package: package, config: config,
                                               peer: peer, heartbeat: heartbeat, report: { _ in })
            }
        }
    }

    public static func serve(root: URL, jobID: String, client: DistributedClient) async throws {
        let helper = try Helper(store: Store(root), id: jobID)
        let request = try await helper.claim()
        let work = Task { try await helper.render(request, client: client) }
        let watcher = Task {
            while !Task.isCancelled {
                helper.poll()
                if helper.cancellation.isCancelled {
                    work.cancel()
                    break
                }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        defer { watcher.cancel() }
        let result = await withTaskCancellationHandler {
            await work.result
        } onCancel: {
            helper.cancellation.cancel()
            work.cancel()
        }
        try helper.update { item in
            switch result {
            case .success:
                item.committed = item.request.total
                item.stop(.complete, "Published \(item.request.generation).")
            case .failure(let error):
                if item.revoked || item.state == .cancelling { item.stop(.cancelled) }
                else if item.state == .pausing || error is CancellationError { item.stop(.paused) }
                else if case DistributedDispatch.DispatchError.waiting = error {
                    item.stop(.waiting, error.localizedDescription)
                } else { item.stop(.failed, error.localizedDescription) }
            }
        }
        try result.get()
    }
}
