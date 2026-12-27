import Foundation
import PolyCore

public struct ExtensionEvent: Identifiable, Sendable {
    public let id = UUID()
    public let time = Date()
    public let extensionID: String
    public let status: String
}

public struct ExtensionResult: Sendable {
    public let operations: [String]
    public let proposedChanges: [String]
    public let extensionID: String
    /// Files to write from `stagedScene`, the document as it will be after the edits.
    public let exports: [ExtensionExport]
    public let stagedScene: DocumentSnapshot
    fileprivate let token: UUID
    fileprivate let before: DocumentSnapshot
    fileprivate let selection: SelectionState
    fileprivate let plan: AutomationPlan
}

private struct ExtensionCatalog: Codable {
    var safeMode = false
    var packages: [Data] = []
}

/// Per-process grants are held by the host, never the extension, and expire on
/// restart. Nothing in a .macpoly package is consulted to discover extensions.
@MainActor
public final class ExtensionHost {
    public static let shared = ExtensionHost(directory:URL.applicationSupportDirectory.appending(path:"MacPoly/Extensions"))
    public private(set) var installed = [ExtensionReview]()
    public private(set) var events = [ExtensionEvent]()
    public private(set) var safeMode = false
    public private(set) var activeID: String?
    /// Why the latest run was refused, for the person using the app.
    public private(set) var diagnostic: String?
    public let forcedSafeMode: Bool
    private let catalog: URL?
    private let executable: URL?
    private var damaged = false
    private var grants = [String:DocumentID]()
    private var enabled = Set<String>()
    private var attempts = [String:Int]()
    private var token: UUID?
    private var owner: UUID?
    private var task: Task<ExtensionResult,any Error>?

    public init(directory: URL? = nil,workerExecutable: URL? = nil,
                forceSafeMode: Bool = false) {
        self.executable = workerExecutable ?? Bundle.main.bundleURL
            .appending(path:"Contents/Helpers/macpoly-extension-worker")
        self.catalog = directory?.appending(path:"Installed-v1.json")
        self.forcedSafeMode = forceSafeMode || ProcessInfo.processInfo.environment["MACPOLY_SAFE_MODE"] == "1"
        safeMode = forcedSafeMode
        guard let catalog, FileManager.default.fileExists(atPath:catalog.path) else { return }
        do {
            let bytes = try ExtensionIO.read(catalog,limit:8 << 20)
            let stored = try JSONDecoder().decode(ExtensionCatalog.self,from:bytes)
            guard stored.packages.count <= 32 else { throw ExtensionFailure.storage }
            let packages = try stored.packages.map(ExtensionReview.init(bytes:))
            guard Set(packages.map(\.id)).count == packages.count else { throw ExtensionFailure.storage }
            installed = packages
            safeMode = forcedSafeMode || stored.safeMode
        } catch {
            damaged = true
            safeMode = true
            log("host",ExtensionFailure.storage.rawValue)
        }
    }

    public func install(_ review: ExtensionReview) throws {
        guard !safeMode else { throw ExtensionFailure.safeMode }
        guard review.manifest.permissions.contains(.network) == false else { throw ExtensionFailure.network }
        guard installed.count < 32, installed.allSatisfy({ $0.id != review.id }) else { throw ExtensionFailure.invalid }
        let list = installed + [review]
        try persist(list,safe:safeMode)
        installed = list
        log(review.id,"installed")
    }

    public func remove(_ id: String) throws {
        revoke(id)
        let list = installed.filter { $0.id != id }
        try persist(list,safe:safeMode)
        installed = list
        log(id,"removed")
    }

    public func setSafeMode(_ value: Bool) throws {
        guard value || !forcedSafeMode else { throw ExtensionFailure.safeMode }
        if value {
            safeMode = true
            cancel()
            enabled.removeAll()
            grants.removeAll()
        }
        try persist(installed,safe:value)
        safeMode = value
        log("host",value ? "safe" : "ready")
    }

    public func grant(_ id: String,documentID: DocumentID,permissions: Set<ExtensionPermission>,
                      reviewedDigest: String? = nil) throws {
        guard !safeMode else { throw ExtensionFailure.safeMode }
        guard let package = installed.first(where:{ $0.id == id }) else { throw ExtensionFailure.disabled }
        guard reviewedDigest == nil || reviewedDigest == package.digest else { throw ExtensionFailure.stale }
        guard !permissions.contains(.network) else { throw ExtensionFailure.network }
        guard permissions == Set(package.manifest.permissions) else { throw ExtensionFailure.denied }
        if activeID == id { cancel() }
        grants[id] = documentID
        enabled.insert(id)
        attempts[id] = 0
        log(id,"granted")
    }

    public func authorized(_ id: String,for documentID: DocumentID) -> Bool {
        !safeMode && grants[id] == documentID && enabled.contains(id)
    }

    public func disable(_ id: String) {
        if activeID == id { cancel() }
        enabled.remove(id)
        log(id,"disabled")
    }

    public func revoke(_ id: String) {
        disable(id)
        grants[id] = nil
        attempts[id] = nil
        log(id,"revoked")
    }

    public func cancel(ifOwnedBy session: UUID? = nil) {
        if let session, session != owner { return }
        if let activeID { log(activeID,ExtensionFailure.cancelled.rawValue) }
        task?.cancel()
        task = nil
        activeID = nil
        owner = nil
        token = nil
    }

    /// Preparing an edit retains no command in the worker. Its response must
    /// pass the host allowlist and the same typed registry used by automation.
    public func prepare(_ id: String,snapshot: DocumentSnapshot,selection: SelectionState = .init(),
                        controls: [String:Double] = [:],file: URL? = nil,
                        images: [URL] = [],services: AutomationServices = .init(),
                        reviewedDigest: String? = nil, owner: UUID? = nil) async throws -> ExtensionResult {
        guard !Task.isCancelled else { throw ExtensionFailure.cancelled }
        guard !safeMode else { throw ExtensionFailure.safeMode }
        guard let package = installed.first(where:{ $0.id == id }) else { throw ExtensionFailure.disabled }
        guard reviewedDigest == nil || reviewedDigest == package.digest else { throw ExtensionFailure.stale }
        guard grants[id] == snapshot.documentID else { throw ExtensionFailure.denied }
        guard attempts[id,default:0] < 2 else { throw ExtensionFailure.restart }
        guard enabled.contains(id) else { throw ExtensionFailure.disabled }
        guard activeID == nil else { throw ExtensionFailure.busy }
        guard !snapshot.isReadOnly else { throw ExtensionFailure.denied }
        guard let executable, executable.isFileURL, FileManager.default.isExecutableFile(atPath:executable.path) else {
            throw ExtensionFailure.isolation
        }
        let manifest = package.manifest
        guard (file != nil) == manifest.permissions.contains(.file) else { throw ExtensionFailure.file }
        guard images.isEmpty != manifest.permissions.contains(.image) else { throw ExtensionFailure.image }
        let values = try manifest.parameters(controls)
        let ticket = UUID()
        token = ticket
        self.owner = owner
        activeID = id
        diagnostic = nil
        log(id,"started")
        let job = Task.detached(priority:.userInitiated) {
            try await Self.stage(manifest,snapshot,selection,values,file,images,services,ticket,executable)
        }
        task = job
        do {
            let result = try await withTaskCancellationHandler(operation:{ try await job.value },onCancel:{ job.cancel() })
            guard token == ticket, !Task.isCancelled else { throw ExtensionFailure.cancelled }
            attempts[id] = 0
            task = nil
            log(id,"review")
            return result
        } catch {
            let rejection = error as? ExtensionRejection
            let failure = rejection?.failure ?? error as? ExtensionFailure ?? .invalidReply
            if token == ticket {
                diagnostic = rejection?.safeDetail
                if failure != .cancelled && failure != .file && failure != .image {
                    attempts[id,default:0] += 1
                    if attempts[id,default:0] >= 2 { enabled.remove(id) }
                }
                task = nil
                token = nil
                self.owner = nil
                activeID = nil
                log(id,failure.rawValue)
            }
            throw failure
        }
    }

    /// No suspension between authorization and the single undoable edit. Staged
    /// exports appear first and are withdrawn if the edit is refused.
    public func commit(_ result: ExtensionResult,snapshot: DocumentSnapshot,
                       selection: SelectionState = .init(),publication: (any ExtensionPublication)? = nil,
                       apply: (AutomationPlan) throws -> Void) throws {
        guard token == result.token else { throw ExtensionFailure.stale }
        guard result.exports.isEmpty == (publication == nil) else { throw ExtensionFailure.export }
        // Consume the review before calling application code, including
        // any synchronous history observers that could re-enter this method.
        token = nil
        owner = nil
        activeID = nil
        guard authorized(result.extensionID,for:snapshot.documentID), result.before == snapshot,
              result.selection == selection, result.plan.revision == snapshot.revision,
              !Task.isCancelled else { throw ExtensionFailure.stale }
        do {
            try publication?.publish()
            try apply(result.plan)
        } catch {
            publication?.withdraw()
            throw error
        }
        log(result.extensionID,"applied")
    }

    private func persist(_ list: [ExtensionReview],safe: Bool) throws {
        guard !damaged else { throw ExtensionFailure.storage }
        guard let catalog else { return }
        do {
            let data = try JSONEncoder().encode(ExtensionCatalog(safeMode:safe,packages:list.map(\.bytes)))
            guard data.count <= 8 << 20 else { throw ExtensionFailure.storage }
            try FileManager.default.createDirectory(at:catalog.deletingLastPathComponent(),withIntermediateDirectories:true,
                                                    attributes:[.posixPermissions:0o700])
            try data.write(to:catalog,options:.atomic)
        } catch { throw ExtensionFailure.storage }
    }

    // Only bounded host-generated codes and validated IDs enter the log.
    private func log(_ id: String,_ status: String) {
        events.insert(.init(extensionID:installed.contains(where:{ $0.id == id }) ? id : "host",status:status),at:0)
        if events.count > 64 { events.removeLast() }
    }

    /// Host work on a reply is bounded separately from the worker's own limit.
    nonisolated private static let hostBudget = Duration.seconds(30)

    nonisolated private static func stage(_ manifest: ExtensionManifest,_ snapshot: DocumentSnapshot,
                                          _ selection: SelectionState,_ controls: [String:Double],_ file: URL?,
                                          _ images: [URL],_ services: AutomationServices,
                                          _ token: UUID,_ executable: URL) async throws -> ExtensionResult {
        guard !Task.isCancelled else { throw ExtensionFailure.cancelled }
        let contents = try file.map { url -> String in
            let data = try ExtensionIO.read(url,limit:1 << 20)
            guard let string = String(data:data,encoding:.utf8) else { throw ExtensionFailure.file }
            return string
        }
        let supplied = try ExtensionImages.read(images)
        let input: String, offer: ExtensionOffer
        if manifest.version == 1 {
            (input,offer) = try firstVersionInput(manifest,snapshot,selection,controls,contents)
        } else {
            (input,offer) = try ExtensionDisclosure.input(manifest,snapshot:snapshot,selection:selection,controls:controls,
                                                          file:contents,images:supplied)
        }
        let request = ExtensionRequest(script:manifest.script,input:input,timeoutMS:manifest.timeoutMS,
                                       version:manifest.version == 1 ? nil : manifest.version)
        let reply = try await ExtensionWorker.run(executable:executable,request:request)
        let proposal = try ExtensionPolicy.review(reply,manifest:manifest,offer:offer)
        guard !Task.isCancelled else { throw ExtensionFailure.cancelled }
        var plan = AutomationPlan(documentID:snapshot.documentID,revision:snapshot.revision,command:nil,
                                  selection:selection,reply:Data())
        var scene = snapshot
        if let checked = proposal.request {
            var available = services
            available.images.merge(supplied.map { ($0.id,$0) }) { $1 }
            let deadline = ContinuousClock.now + hostBudget
            do {
                (plan,scene) = try AutomationRegistry.preview(checked,snapshot:snapshot,selection:selection,services:available,
                    cancelled:{ Task.isCancelled || ContinuousClock.now > deadline })
            } catch is CancellationError {
                throw Task.isCancelled ? ExtensionFailure.cancelled : ExtensionFailure.time
            } catch {
                throw ExtensionRejection(failure:.invalidReply,detail:error.localizedDescription)
            }
        }
        return ExtensionResult(operations:proposal.operations,proposedChanges:proposal.changes,extensionID:manifest.id,
                               exports:proposal.exports,stagedScene:scene,token:token,before:snapshot,
                               selection:selection,plan:plan)
    }

    nonisolated private static func firstVersionInput(_ manifest: ExtensionManifest,_ snapshot: DocumentSnapshot,
                                                      _ selection: SelectionState,_ controls: [String:Double],
                                                      _ contents: String?) throws -> (String,ExtensionOffer) {
        var objects: [ExtensionInput.Item]?
        var offer = ExtensionOffer(fresh:(0..<256).map { _ in UUID().uuidString.lowercased() })
        if manifest.permissions.contains(.read) {
            guard snapshot.objectOrder.count <= 8192 else { throw ExtensionFailure.invalid }
            let selected = Set(selection.selectedObjectIDs)
            objects = try snapshot.objectOrder.map { id in
                guard let obj = snapshot.objects[id], obj.name.utf8.count <= 1024 else { throw ExtensionFailure.invalid }
                return .init(id:id.uuidString,name:obj.name,translation:obj.transform.translation,
                             scale:obj.transform.scale,selected:selected.contains(id))
            }
            offer.objects = Set(snapshot.objectOrder.map(\.rawValue))
        }
        // API 1 has always listed its operations in this order.
        let operations = ["object.add","object.transform","object.rename","selection.set"]
        let input = ExtensionInput(operations:operations,controls:controls,objects:objects,file:contents,ids:offer.fresh)
        return (String(decoding:try JSONEncoder().encode(input),as:UTF8.self),offer)
    }
}
