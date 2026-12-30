import Darwin
import Foundation
import PolyJobs

/// The pilot accepts installation paths only from the local operator. Job and
/// pairing files cannot nominate a Python interpreter, a script or a worker CLI.
enum DistributedHost {
    static let help = """
    macpoly distributed check <job.json> <python3> <transfer.py> <pair.json> [pair.json ...]
    macpoly distributed run|resume <job.json> <python3> <transfer.py> <reviewID> <pair.json> [pair.json ...]
    """

    static func run(_ args: [String]) async -> CLIExitCode {
        if args.first == "serve" {
            guard args.count == 2 else { return .usage }
            do {
                try await DistributedStudio.serve(jobID: args[1])
                return .ok
            } catch {
                CLIIO.writeStderr("Distributed helper: \(error.localizedDescription)\n")
                return .invalidInput
            }
        }
        let check = args.first == "check"
        guard args.count >= (check ? 5 : 6) else {
            CLIIO.writeStderr(help + "\n")
            return .usage
        }
        let token = RenderCancellationToken()
        let signals = RenderCommand.SignalController(token: token)
        defer { signals.stop() }
        do {
            func path(_ n: Int) -> URL { URL(fileURLWithPath: args[n]).standardizedFileURL }
            let cli = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
            let client = DistributedClient(python: path(2), driver: path(3), cli: cli, scratch: FileManager.default.temporaryDirectory)
            var list = [DistributedBatch.Peer]()
            var urls = [String: URL]()
            for index in (check ? 4 : 5)..<args.count {
                let peer = try await client.check(path(index))
                list.append(peer)
                urls[peer.info.workerID] = path(index)
            }
            let batch = try DistributedBatch(file: path(1), peers: list)
            if check {
                try DistributedCommand.emit(batch.review)
                return .ok
            }
            let pairs = Dictionary(uniqueKeysWithValues: list.map { ($0.info.workerID,$0) })
            let configs = urls
            let result = try await batch.run(approved: args[4], resume: args[0] == "resume", cancellation: token) { receipt in
                CLIIO.writeStderr("Verified \(receipt.lease.frame.shot) \(receipt.lease.frame.frame) on \(receipt.lease.workerID)\n")
            } transfer: { lease, package, heartbeat in
                guard let peer = pairs[lease.workerID], let config = configs[lease.workerID] else {
                    throw DistributedError("Worker no longer paired.")
                }
                return try await client.render(lease, package: package, config: config, peer: peer, heartbeat: heartbeat) { data in
                    CLIIO.writeStderr(String(decoding: data, as: UTF8.self))
                }
            }
            try DistributedCommand.emit(result)
            return .ok
        } catch {
            CLIIO.writeStderr("Distributed delivery: \(error.localizedDescription)\n")
            return token.isCancelled || error is CancellationError ? .interrupted : .invalidInput
        }
    }
}
