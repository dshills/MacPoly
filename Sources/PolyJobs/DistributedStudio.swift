import Foundation

/// Shared native, MCP and scripting entry point. Trust is local to the operator.
/// A project or remote request cannot choose executables, trust roots or the spool.
public enum DistributedStudio {
    public enum Client: String, Codable, Sendable { case native, mcp, script }

    private struct Request: Decodable {
        let action: String
        var path, workerID, fingerprint, reviewID, submissionID, jobID, audience: String?
        var workerIDs: [String]?
        var mode, backend: String?
        var includeLocal: Bool?
        func file() throws -> URL {
            guard let path, path.hasPrefix("/"), !path.utf8.contains(0) else {
                throw DistributedError("INVALID_INPUT: Choose an absolute job or pairing path.")
            }
            return URL(fileURLWithPath: path).standardizedFileURL
        }
    }

    private struct Pair: Codable {
        let id, build, host: String
        let port: Int
        let cert, key, peer: String
        let backend: DistributedWorkerInfo.Backend?

        func validate() throws -> Device {
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
            guard (1...64).contains(id.utf8.count), id.unicodeScalars.allSatisfy(allowed.contains),
                  (1...128).contains(build.utf8.count), build.utf8.allSatisfy({ (33...126).contains($0) }),
                  (1...65535).contains(port), (1...253).contains(host.utf8.count),
                  host.utf8.allSatisfy({ (33...126).contains($0) }),
                  [cert,key,peer].allSatisfy({ $0.hasPrefix("/") && !$0.utf8.contains(0) }) else {
                throw DistributedError("INVALID_PAIR: Check the worker ID, address, build and absolute credential paths.")
            }
            let pem = URL(fileURLWithPath: peer)
            guard try pem.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max <= 65536 else {
                throw DistributedError("INVALID_PAIR: Oversized public certificate.")
            }
            let parts = try String(contentsOf: pem, encoding: .ascii)
                .split(whereSeparator: \.isNewline).map(String.init)
            guard parts.first == "-----BEGIN CERTIFICATE-----", parts.last == "-----END CERTIFICATE-----",
                  let der = Data(base64Encoded: parts.dropFirst().dropLast().joined()), !der.isEmpty else {
                throw DistributedError("INVALID_PAIR: Supply one PEM worker certificate.")
            }
            return Device(id: id, build: build, host: host, port: port, fingerprint: DistributedPackage.digest(der), backend: backend ?? .metal)
        }
    }

    private struct Device: Codable {
        let id, build, host: String
        let port: Int
        let fingerprint: String
        let backend: DistributedWorkerInfo.Backend?
    }

    private struct Registration: Codable {
        let device: Device
        let configHash, certHash: String
    }

    private struct Grant: Codable {
        let review: String
        let audience: Client
        let expires: Date
    }

    private struct VisibleJob: Encodable {
        let jobID, state, message: String
        let committed, total: Int

        init(_ job: DistributedSpool.Job) {
            jobID = job.jobID
            state = job.state
            committed = job.committed
            total = job.total
            message = job.message
        }
    }

    static var directory: URL {
        let files = FileManager.default
        #if DEBUG
        if let root = ProcessInfo.processInfo.environment["MACPOLY_DISTRIBUTED_TEST_ROOT"], root.hasPrefix("/") {
            return URL(fileURLWithPath: root, isDirectory: true)
        }
        #endif
        return files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacPoly/Render Network", isDirectory: true)
    }

    private static var spool: URL { directory.appendingPathComponent("Jobs", isDirectory: true) }
    private static var peers: URL { directory.appendingPathComponent("Workers", isDirectory: true) }

    private static var cli: URL {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["MACPOLY_DISTRIBUTED_TEST_CLI"], path.hasPrefix("/") {
            return URL(fileURLWithPath: path)
        }
        #endif
        if Bundle.main.bundleURL.pathExtension == "app" {
            return Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/macpoly")
        }
        return Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
    }

    private static func client() throws -> DistributedClient {
        let files = FileManager.default
        let tools = cli.deletingLastPathComponent()
        var driver = tools.deletingLastPathComponent().appendingPathComponent("Resources/Scripting/transfer.py")
        if !files.fileExists(atPath: driver.path) { driver = tools.appendingPathComponent("transfer.py") }
        guard files.isReadableFile(atPath: driver.path) else {
            throw DistributedError("NO_TRANSPORT: Use the bundled MacPoly helper or build the CLI with transfer.py.")
        }
        guard let python = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3"].first(where: files.isExecutableFile(atPath:)) else {
            throw DistributedError("NO_TRANSPORT: This render coordinator requires Python 3 with TLS 1.3.")
        }
        return DistributedClient(python: URL(fileURLWithPath: python), driver: driver,
                                 cli: cli, scratch: files.temporaryDirectory)
    }

    private static func ensure(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw DistributedError("INVALID_ROOT: Expected a private local directory.")
        }
    }

    private static func pairURL(_ id: String) -> URL {
        peers.appendingPathComponent(DistributedPackage.digest(Data(id.utf8)) + ".json")
    }

    private static func registrations() throws -> [Registration] {
        guard FileManager.default.fileExists(atPath: peers.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: peers, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "trusted" }
            .map { try DeliveryFiles.decode(Registration.self, at: $0) }
            .sorted { $0.device.id < $1.device.id }
    }

    private static func registered(_ id: String) throws -> URL {
        let url = pairURL(id)
        guard let registration = try? DeliveryFiles.decode(Registration.self, at: url.appendingPathExtension("trusted")),
              registration.device.id == id,
              try DeliveryFiles.digest(url) == registration.configHash else {
            throw DistributedError("NOT_PAIRED: Pair the selected worker first.")
        }
        let pair = try DeliveryFiles.decode(Pair.self, at: url)
        guard try pair.validate().fingerprint == registration.device.fingerprint,
              try DeliveryFiles.digest(URL(fileURLWithPath: pair.cert)) == registration.certHash else {
            throw DistributedError("NOT_PAIRED: The certificate changed. Pair again.")
        }
        return url
    }

    private static func workers(_ request: Request, client audience: Client) async throws -> Data {
        if request.action == "list" {
            return try DeliveryFiles.encode(["workers": registrations().map(\.device)])
        }
        guard audience == .native else { throw DistributedError("NOT_PERMITTED: Review trust on this Mac.") }
        if request.action == "revoke", let id = request.workerID {
            let url = pairURL(id)
            try FileManager.default.removeItem(at: url.appendingPathExtension("trusted"))
            try DistributedSpool.revoke(root: spool, cli: cli, pair: url)
            try FileManager.default.removeItem(at: url)
            return try DeliveryFiles.encode(["revoked": id])
        }
        let pair = try DeliveryFiles.decode(Pair.self, at: request.file())
        let device = try pair.validate()
        if request.action == "previewPair" { return try DeliveryFiles.encode(device) }
        guard request.action == "pair", request.fingerprint == device.fingerprint else {
            throw DistributedError("REVIEW_CHANGED: Verify the worker fingerprint again.")
        }
        let url = pairURL(pair.id)
        try ensure(peers)
        guard try !registrations().contains(where: { $0.device.id == pair.id || $0.device.fingerprint == device.fingerprint }) else {
            throw DistributedError("ALREADY_PAIRED: Revoke the existing pairing before changing it.")
        }
        let certHash = try DeliveryFiles.digest(URL(fileURLWithPath: pair.cert))
        try DeliveryFiles.encode(pair).write(to: url, options: .withoutOverwriting)
        do {
            let configHash = try DeliveryFiles.digest(url)
            let checked = try await client().check(url)
            guard checked.info.workerID == pair.id, try pair.validate().fingerprint == device.fingerprint else {
                throw DistributedError("REVIEW_CHANGED: The worker identity changed.")
            }
            let entry = Registration(device: device, configHash: configHash, certHash: certHash)
            try DeliveryFiles.encode(entry).write(to: url.appendingPathExtension("trusted"), options: .withoutOverwriting)
            return try DeliveryFiles.encode(device)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    public static func serve(jobID: String) async throws {
        try await DistributedSpool.serve(root: spool, jobID: jobID, client: client())
    }

    public static func call(tool: String, arguments: Data, client audience: Client) async throws -> Data {
        let request = try JSONDecoder().decode(Request.self, from: arguments)
        if tool == "render_workers" { return try await workers(request, client: audience) }
        if tool == "render_jobs" {
            let visible = try DistributedSpool.list(root: spool).filter { audience == .native || $0.audience == audience.rawValue }
            if request.action == "list" { return try DeliveryFiles.encode(["jobs": visible.map(VisibleJob.init)]) }
            guard let id = request.jobID, let job = visible.first(where: { $0.jobID == id }) else {
                throw DistributedError("NOT_PERMITTED: No such job in this session.")
            }
            if audience == .script {
                guard try request.file().path == job.path else { throw DistributedError("NOT_PERMITTED: Choose the job file.") }
            }
            return try DeliveryFiles.encode(VisibleJob(DistributedSpool.control(root: spool, cli: cli, jobID: id, action: request.action)))
        }
        guard tool == "render_dispatch", let ids = request.workerIDs,
              (1...64).contains(ids.count), Set(ids).count == ids.count else {
            throw DistributedError("INVALID_REQUEST: Choose one or more distinct workers.")
        }
        guard request.mode == "pool" || (request.mode == "single" && ids.count == 1),
              request.includeLocal != true else {
            throw DistributedError("INVALID_REQUEST: Select one remote worker or a remote pool.")
        }
        let file = try request.file()
        let pairs = try ids.map(registered)
        let selected = try pairs.map { try DeliveryFiles.decode(Pair.self, at: $0).backend ?? .metal }
        let expected = Set(selected).count > 1 ? "mixed" : selected[0].rawValue
        guard request.backend == expected else {
            throw DistributedError("UNSUPPORTED_FEATURE: Requested backend does not match the selected workers.")
        }
        let transport = try client()
        var devices = [DistributedBatch.Peer]()
        for url in pairs { devices.append(try await transport.check(url)) }
        let batch = try DistributedBatch(file: file, peers: devices)
        let review = batch.review
        guard Set(review.backends.values) == Set(selected.map(\.rawValue)) else {
            throw DistributedError("INVALID_REQUEST: Choose enough independent shots for the selected backends.")
        }
        if request.action == "check" { return try DeliveryFiles.encode(review) }
        guard request.reviewID == review.reviewID else {
            throw DistributedError("REVIEW_CHANGED: Check the job again before sending data.")
        }

        let grants = directory.appendingPathComponent("Approvals")
        let recipient = request.action == "grant" ? Client(rawValue: request.audience ?? "") : audience
        guard let recipient else { throw DistributedError("INVALID_REQUEST: Select an automation client.") }
        let grantURL = grants.appendingPathComponent("\(review.reviewID).\(recipient.rawValue).json")
        if request.action == "grant", audience == .native, recipient != .native {
            try ensure(grants)
            try DeliveryFiles.write(Grant(review: review.reviewID, audience: recipient,
                                          expires: Date().addingTimeInterval(600)), at: grantURL)
            return try DeliveryFiles.encode(["granted": recipient.rawValue])
        }
        guard request.action == "submit" else { throw DistributedError("INVALID_REQUEST: Unknown render action.") }
        let submission = request.submissionID ?? review.reviewID
        if audience != .native {
            let id = try DeliveryFiles.identity([audience.rawValue, submission])
            if try DistributedSpool.list(root: spool).contains(where: { $0.jobID == id }) {
                // Only an exact duplicate can return the original job without a second grant.
                let prior = try DistributedSpool.submit(root: spool, cli: cli, file: file, pairs: pairs,
                                                        approved: review.reviewID, submissionID: submission,
                                                        audience: audience.rawValue)
                return try DeliveryFiles.encode(VisibleJob(prior))
            }
            guard let grant = try? DeliveryFiles.decode(Grant.self, at: grantURL),
                  grant.audience == audience, grant.expires > Date(), grant.review == review.reviewID else {
                throw DistributedError("NOT_PERMITTED: Approve this exact job and client in Render Network first.")
            }
            // Consumption is exclusive. A failed submission requires fresh review.
            try FileManager.default.removeItem(at: grantURL)
        }
        try ensure(spool)
        let job = try DistributedSpool.submit(root: spool, cli: cli, file: file, pairs: pairs, approved: review.reviewID,
                                              submissionID: submission, audience: audience.rawValue)
        return try DeliveryFiles.encode(VisibleJob(job))
    }
}
