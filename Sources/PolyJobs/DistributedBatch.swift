import Foundation

/// A host supplies only paired peers and a transport. No path in a project can choose a peer.
public actor DistributedBatch {
    public struct Peer: Sendable {
        public let info: DistributedWorkerInfo
        public let identity: String
        public init(_ info: DistributedWorkerInfo, identity: String) {
            self.info = info
            self.identity = identity
        }
    }

    public struct Review: Codable, Sendable {
        public let reviewID, generation: String
        public let assignment, backends: [String: String]
        public let frames, coldAssetBytes, filmBytes: Int
        public let assets: [String]
    }

    public typealias Transfer = @Sendable (DistributedQueue.Lease, DistributedPackage, @escaping DistributedDispatch.Heartbeat) async throws -> DistributedDispatch.Film
    public nonisolated let review: Review
    private let source: DistributedExport
    private let plan: DeliveryPlan
    private let root: URL
    private let frames: [DistributedQueue.Frame]
    private let workers: [DistributedQueue.Worker]
    private let renderer: String
    private var running = false

    public init(file: URL, peers: [Peer]) throws {
        let plan = try DeliveryPlan.load(file)
        let root = file.deletingLastPathComponent()
        guard (1...64).contains(peers.count), Set(peers.map(\.info.workerID)).count == peers.count,
              Set(peers.map(\.identity)).count == peers.count else {
            throw DistributedError("Choose distinct paired workers.")
        }
        let source = try DistributedExport(plan: plan, root: root)
        let files = DeliveryFiles(root: root, plan: plan)
        let input = try files.input(plan.package)
        let deviceProfiles = try peers.map { peer in
            try DeliveryFiles.identity(["surface-1", peer.info.backend.rawValue, peer.info.build, peer.identity])
        }
        let workers = zip(peers, deviceProfiles).map { peer, profile in
            DistributedQueue.Worker(id: peer.info.workerID, profile: profile, memoryBytes: 0,
                                    transferBytes: peer.info.maxBytes)
        }
        let renderer = try DeliveryFiles.identity(deviceProfiles)
        var assignment = [String: String](), backends = [String: String]()
        let shots = plan.shots.filter { $0.graph == nil }
        var choices = [String: Int]()
        for (index, shot) in shots.enumerated() {
            choices[shot.name] = index % peers.count
            let assigned = peers[index % peers.count].info
            assignment[shot.name] = assigned.workerID
            backends[shot.name] = assigned.backend.rawValue
        }
        var frames = [DistributedQueue.Frame]()
        var keys = [try DeliveryFiles.digest(file), try DeliveryFiles.digest(input.appendingPathComponent("manifest.json")),
                    renderer, root.standardizedFileURL.path]
        var assets = [String: Int](), coldBytes = 0
        var sent = [String: Set<String>]()
        let filmBytes = plan.width * plan.height * 16
        for task in source.schedule.tasks {
            guard let index = choices[task.shot] else { continue }
            try Task.checkCancellation()
            try autoreleasepool {
                let package = try source.frame(task)
                let peer = peers[index].info
                try peer.check(package.scene, expected: peer.backend, buildID: peer.build)
                if peer.backend == .cudaOptix {
                    let textures = package.scene.materials.compactMap(\.texture)
                    guard package.scene.lights.count <= 16,
                          textures.allSatisfy({ $0.width == textures.first?.width && $0.height == textures.first?.height }) else {
                        throw DistributedError("UNSUPPORTED_FEATURE: RTX requires equal texture dimensions and at most 16 lights.")
                    }
                }
                let digest = DistributedPackage.digest(try DistributedPackage.manifest(package.scene))
                keys += [peer.workerID, digest]
                var size = 0
                for (key, blob) in package.blobs {
                    assets[key] = blob.count
                    size += blob.count
                    if sent[peer.workerID, default: []].insert(key).inserted { coldBytes += blob.count }
                }
                frames.append(.init(shot: task.shot, frame: task.frame, sceneDigest: digest, profile: deviceProfiles[index],
                                    transferBytes: size + filmBytes, pinnedWorker: peer.workerID))
            }
        }
        guard !frames.isEmpty else { throw DistributedError("Choose a source shot for distribution.") }
        self.plan = plan
        self.root = root
        self.workers = workers
        self.frames = frames
        self.renderer = renderer
        self.source = source
        review = Review(reviewID: try DeliveryFiles.identity(keys), generation: plan.generation,
                        assignment: assignment, backends: backends, frames: frames.count, coldAssetBytes: coldBytes,
                        filmBytes: filmBytes * frames.count, assets: assets.keys.sorted())
    }

    private func package(_ frame: DistributedQueue.Frame) throws -> DistributedPackage {
        let package = try source.frame(.init(shot: frame.shot, frame: frame.frame))
        guard try DistributedPackage.digest(DistributedPackage.manifest(package.scene)) == frame.sceneDigest else {
            throw DistributedDispatch.TransferFailure(.invalidInput, "Source changed since review.")
        }
        return package
    }

    public func run(approved: String, resume: Bool, cancellation: RenderCancellationToken,
                    paused: @escaping @Sendable () -> Bool = { false },
                    restored: @escaping @Sendable (Int) -> Void = { _ in },
                    progress: @escaping @Sendable (DistributedQueue.Receipt) -> Void,
                    transfer: @escaping Transfer) async throws -> DeliveryResult {
        guard approved == review.reviewID else { throw DistributedError("REVIEW_CHANGED: check the source and worker selection again.") }
        guard !running else { throw DistributedError("A batch is already running.") }
        running = true
        defer { running = false }
        let files = DeliveryFiles(root: root, plan: plan)
        let journal = root.appendingPathComponent(".\(plan.generation).distributed")
        let published = try DeliveryFiles.directory(files.final)
        let partial = try DeliveryFiles.directory(files.stage)
        let exists = try DeliveryFiles.directory(journal)
        guard resume ? exists : !(published || partial || exists) else {
            throw DistributedError("Check the generation name and resume option.")
        }
        let queue = try DistributedQueue(directory: journal, submissionID: approved, sourceDigest: approved,
                                         frames: frames, allowedWorkers: Set(workers.map(\.id)))
        if resume { try await queue.resume() }
        restored(await queue.status().committed)
        try await DistributedDispatch.run(queue: queue, workers: workers, cancelled: { cancellation.isCancelled },
                                          paused: paused, progress: progress) { lease, heartbeat in
            let package = try await self.package(lease.frame)
            let result = try await transfer(lease, package, heartbeat)
            do { try package.validateFilm(result.data) } catch {
                throw DistributedDispatch.TransferFailure(.invalidResult, error.localizedDescription)
            }
            return result
        }
        if paused() { throw DistributedDispatch.DispatchError.paused }
        var outputs = [String: (URL, String)]()
        for frame in frames {
            guard let receipt = await queue.receipt(for: frame) else { throw DistributedError("Missing accepted frame.") }
            outputs[frame.sceneDigest] = (queue.outputURL(for: frame), receipt.sha256)
        }
        return try DistributedDelivery.run(plan, root: root, rendererIdentity: renderer, resume: resume,
                                            cancellation: cancellation) { package in
            let digest = DistributedPackage.digest(try DistributedPackage.manifest(package.scene))
            guard let (file, hash) = outputs[digest] else { throw DistributedError("Reviewed scene changed before delivery.") }
            let bytes = try Data(contentsOf: file)
            guard DistributedPackage.digest(bytes) == hash else { throw DistributedError("Accepted film changed before delivery.") }
            return bytes
        }
    }
}
