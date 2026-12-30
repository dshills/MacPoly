import Foundation

/// Temporary host for the LAN pilot. The caller supplies trusted local tool paths.
/// Nothing read from a scene, job file or worker may select an executable.
public struct DistributedClient: Sendable {
    public let python, driver, cli, scratch: URL
    public init(python: URL, driver: URL, cli: URL, scratch: URL) {
        self.python = python
        self.driver = driver
        self.cli = cli
        self.scratch = scratch
    }

    private struct Pairing: Decodable {
        let id, build, peer: String
        let backend: DistributedWorkerInfo.Backend?
    }

    private struct Result: Decodable {
        let sha256, scene, workerID, epoch, attempt: String
        let backend: DistributedWorkerInfo.Backend
        let tracerRevision: Int?
        let uploaded, returned: Int
        let prepareSeconds, renderSeconds, returnSeconds: Double
    }

    private func call(_ operation: String, config: URL, job: String, epoch: Int,
                      options: [String] = [], contact: URL? = nil,
                      heartbeat: DistributedDispatch.Heartbeat? = nil) async throws -> Data {
        let task = Process()
        task.executableURL = python
        task.arguments = ["-IB", driver.path, operation, "--config", config.path, "--job", job,
                          "--epoch", String(epoch)] + options
        let pipe = Pipe()
        task.standardOutput = pipe
        try Task.checkCancellation()
        try task.run()
        var last: Date?
        do {
            while task.isRunning {
                try await Task.sleep(for: .milliseconds(80))
                if let contact, let heartbeat,
                   let stamp = try? contact.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                   stamp != last {
                    last = stamp
                    try await heartbeat()
                }
            }
        } catch {
            if task.isRunning { task.terminate() }
            task.waitUntilExit()
            throw error
        }
        if operation == "transfer", task.terminationReason == .exit, task.terminationStatus == 75 {
            throw DistributedDispatch.TransferFailure(.capacity, "Free GPU memory on the paired RTX worker, then resume.")
        }
        guard task.terminationStatus == 0 else { throw DistributedError("The paired worker could not complete \(operation).") }
        return try pipe.fileHandleForReading.readToEnd() ?? Data()
    }

    private func identity(_ path: URL) throws -> String {
        let pairing = try DeliveryFiles.decode(Pairing.self, at: path)
        guard pairing.peer.hasPrefix("/") else { throw DistributedError("Use absolute certificate paths.") }
        return try DeliveryFiles.digest(URL(fileURLWithPath: pairing.peer))
    }

    public func check(_ path: URL) async throws -> DistributedBatch.Peer {
        let pair = try DeliveryFiles.decode(Pairing.self, at: path)
        let identity = try identity(path)
        let expected = pair.backend ?? .metal
        let response = try await call("info", config: path, job: "check", epoch: 1,
                                      options: ["--expected-backend", expected.rawValue])
        let info = try JSONDecoder().decode(DistributedWorkerInfo.self, from: response)
        guard info.workerID == pair.id, info.build == pair.build, info.backend == expected else {
            throw DistributedError("Unrecognized worker.")
        }
        if expected == .cudaOptix {
            struct Capability: Decodable { let qualified, enabled: Bool }
            let flags = try JSONDecoder().decode(Capability.self, from: response)
            guard flags.qualified && flags.enabled else { throw DistributedError("RTX worker failed qualification.") }
        }
        return .init(info, identity: identity)
    }

    public func render(_ lease: DistributedQueue.Lease, package: DistributedPackage, config: URL,
                       peer: DistributedBatch.Peer, heartbeat: @escaping DistributedDispatch.Heartbeat,
                       report: @Sendable (Data) -> Void) async throws -> DistributedDispatch.Film {
        let dir = scratch.appendingPathComponent(lease.attemptID)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("input")
        let output = dir.appendingPathComponent("film")
        let contact = dir.appendingPathComponent("heartbeat")
        try package.write(to: input)
        guard try identity(config) == peer.identity, peer.info.workerID == lease.workerID else {
            throw DistributedDispatch.TransferFailure(.invalidInput, "Worker changed since review.")
        }
        let data = try await call("transfer", config: config, job: lease.jobID, epoch: lease.epoch,
                                  options: ["--attempt", lease.attemptID, "--cli", cli.path, "--package", input.path,
                                            "--digest", lease.frame.sceneDigest, "--output", output.path,
                                            "--heartbeat", contact.path, "--expected-peer", peer.identity,
                                            "--expected-backend", peer.info.backend.rawValue,
                                            "--expected-id", peer.info.workerID, "--expected-build", peer.info.build],
                                  contact: contact, heartbeat: heartbeat)
        let result = try JSONDecoder().decode(Result.self, from: data)
        guard result.backend == peer.info.backend, result.tracerRevision == peer.info.tracerRevision,
              result.scene == lease.frame.sceneDigest, result.epoch == String(lease.epoch),
              result.workerID == lease.workerID, result.attempt == lease.attemptID,
              result.returned == package.scene.width * package.scene.height * 16 else {
            throw DistributedDispatch.TransferFailure(.invalidResult, "Mismatched worker response.")
        }
        report(data)
        return (try Data(contentsOf: output), result.sha256)
    }
}
