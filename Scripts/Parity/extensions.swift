import Foundation
import PolyCore

@main
struct ExtensionProbe {
    static func main() async {
        do { try await probe() }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8))
            exit(1)
        }
    }

    struct Mismatch: LocalizedError {
        var errorDescription: String?
        init(_ message: String) { self.errorDescription = message }
    }

    static func require(_ condition: Bool,_ message: String) throws {
        guard condition else { throw Mismatch(message) }
    }

    @MainActor static func expect(_ error: ExtensionFailure,_ work: () async throws -> Void) async throws {
        do { try await work(); throw Mismatch("Expected \(error.rawValue) but action succeeded.") }
        catch let actual as ExtensionFailure {
            try require(actual == error,"Expected \(error.rawValue), received \(actual.rawValue).")
        }
    }

    @MainActor static func probe() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path:UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:root) }
        let examples = URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? "Examples/Extensions")
        guard CommandLine.arguments.count == 3 else {
            throw Mismatch("Supply the examples directory and the independently signed worker executable.")
        }
        let worker = URL(fileURLWithPath: CommandLine.arguments[2])
        let host = ExtensionHost(directory:root, workerExecutable:worker)
        let initial = DocumentSnapshot.makeDefault()
        let selection = initial.defaultInitialSelection
        let history = TransactionHistory(initialSnapshot:initial)
        let source = initial.semanticHash()

        func install(_ package: ExtensionReview) throws {
            try host.install(package)
            try host.grant(package.id,documentID:initial.documentID,permissions:Set(package.manifest.permissions))
        }

        func sample(_ id: String,_ script: String,timeout: Int = 2000) throws -> ExtensionReview {
            let fields: [String:Any] = ["version":1,"id":id,"title":"Probe","kind":"operation",
                                        "permissions":["document.edit"],"timeoutMS":timeout,"controls":[],"script":script]
            return try ExtensionReview(bytes:JSONSerialization.data(withJSONObject:fields))
        }

        func apply(_ result: ExtensionResult) throws {
            try host.commit(result,snapshot:history.currentSnapshot,selection:selection) { plan in
                guard let edit = plan.command, history.commit(command:edit).isCommitted else {
                    throw Mismatch("Expected one undoable command.")
                }
            }
            try require(history.currentSnapshot.semanticHash() != source,"No semantic change.")
        }

        let panel = try ExtensionReview(url:examples.appending(path:"Lift.mpx"))
        // A valid Apple system executable still lacks the worker's exact sandbox identity.
        // It must never be resumed. No fallback to the host or standalone CLI.
        let wrong = ExtensionHost(workerExecutable:URL(fileURLWithPath:"/usr/bin/true"))
        try wrong.install(panel)
        try wrong.grant(panel.id,documentID:initial.documentID,permissions:[.read,.edit])
        try await expect(.isolation) { _ = try await wrong.prepare(panel.id,snapshot:initial) }
        try host.install(panel)
        try await expect(.denied) { _ = try await host.prepare(panel.id,snapshot:initial) }
        try host.grant(panel.id,documentID:initial.documentID,permissions:[.read,.edit])
        try await expect(.denied) { _ = try await host.prepare(panel.id,snapshot:.makeDefault()) }
        try await expect(.file) {
            _ = try await host.prepare(panel.id,snapshot:initial,file:examples.appending(path:"markers.json"))
        }
        for (id,script) in [("denied-file","return api.readFile()"),("denied-network","return api.network()"),
                            ("denied-globals","return fetch('https://example.invalid')")] {
            let package = try sample(id,script)
            try install(package)
            try await expect(.failed) { _ = try await host.prepare(package.id,snapshot:initial) }
        }
        let unsupported = try sample("unsupported","return {version:1,commands:[{op:'object.remove',ids:[]}]}")
        try install(unsupported)
        try await expect(.unsupported) { _ = try await host.prepare(unsupported.id,snapshot:initial) }
        let guessed = try sample("guessed","return {version:1,commands:[{op:'object.rename',id:'x',name:'Guess'}]}")
        try install(guessed)
        try await expect(.denied) { _ = try await host.prepare(guessed.id,snapshot:initial) }
        let oversized = try sample("oversized","return 'x'.repeat(1100000)")
        try install(oversized)
        try await expect(.invalidReply) { _ = try await host.prepare(oversized.id,snapshot:initial) }
        let crash = try sample("crash","throw Error('DO-NOT-LOG')",timeout:1500)
        try install(crash)
        for _ in 0..<2 {
            try await expect(.failed) { _ = try await host.prepare(crash.id,snapshot:initial) }
        }
        try await expect(.restart) { _ = try await host.prepare(crash.id,snapshot:initial) }
        try require(host.events.allSatisfy({ !$0.status.contains("DO-NOT-LOG") }),"Unredacted worker exception.")
        let loop = try sample("endless","const pending = {op:'object.rename',name:'Partial'}; while (true) {}",timeout:5000)
        try install(loop)
        let running = Task { try await host.prepare(loop.id,snapshot:initial) }
        try await Task.sleep(for:.milliseconds(150))
        try require(host.activeID == loop.id,"Expected active operation.")
        host.revoke(loop.id)
        try await expect(.cancelled) { _ = try await running.value }
        let timer = try sample("deadline","for (;;) {}",timeout:500)
        try install(timer)
        try await expect(.time) { _ = try await host.prepare(timer.id,snapshot:initial) }
        try require(history.currentSnapshot.semanticHash() == source,"Failed worker changed the shot.")
        let owner = UUID()
        let preview = try await host.prepare(panel.id,snapshot:initial,selection:selection,owner:owner)
        host.cancel(ifOwnedBy:UUID())
        try require(host.activeID == panel.id,"Another panel discarded an unrelated review.")
        host.revoke(panel.id)
        try await expect(.stale) { try apply(preview) }
        try await expect(.denied) { _ = try await host.prepare(panel.id,snapshot:initial) }
        try host.grant(panel.id,documentID:initial.documentID,permissions:[.read,.edit])
        let lift = try await host.prepare(panel.id,snapshot:initial,selection:selection,controls:["height":1.75])
        try apply(lift)
        try await expect(.stale) { try apply(lift) }
        guard let active = selection.activeObjectID,
              let y = initial.objects[active]?.transform.translation.y else { throw Mismatch("No starter object.") }
        try require(history.currentSnapshot.objects[active]?.transform.translation.y == y+1.75,"Panel edit mismatch.")
        _ = try history.undo().get()
        try require(history.currentSnapshot.semanticHash() == source,"Panel did not undo in one step.")
        let oneShot = try await host.prepare(panel.id,snapshot:history.currentSnapshot,selection:selection)
        try host.commit(oneShot,snapshot:history.currentSnapshot,selection:selection) { _ in
            do {
                try host.commit(oneShot,snapshot:history.currentSnapshot,selection:selection) { _ in
                    throw Mismatch("Reentrant approval")
                }
                throw Mismatch("Review consumed twice.")
            } catch ExtensionFailure.stale {}
        }
        let batch = try ExtensionReview(url:examples.appending(path:"Number.mpx"))
        try install(batch)
        let result = try await host.prepare(batch.id,snapshot:history.currentSnapshot,selection:selection)
        try apply(result)
        try require(history.currentSnapshot.objects[active]?.name == "Piece 001","Operator result mismatch.")
        _ = try history.undo().get()
        let importer = try ExtensionReview(url:examples.appending(path:"Markers.mpx"))
        try install(importer)
        try await expect(.file) { _ = try await host.prepare(importer.id,snapshot:initial) }
        let markers = try await host.prepare(importer.id,snapshot:history.currentSnapshot,selection:selection,
                                             file:examples.appending(path:"markers.json"))
        try apply(markers)
        try require(history.currentSnapshot.objects.count == initial.objects.count+3,"Importer count mismatch.")
        _ = try history.undo().get()
        try require(history.currentSnapshot.semanticHash() == source,"Importer did not undo in one step.")
        try host.setSafeMode(true)
        let reopened = ExtensionHost(directory:root)
        try require(reopened.safeMode && !reopened.installed.isEmpty,"Safe mode was lost.")
        try await expect(.safeMode) { _ = try await reopened.prepare(panel.id,snapshot:initial) }
        try reopened.setSafeMode(false)
        try await expect(.denied) { _ = try await reopened.prepare(panel.id,snapshot:initial) }
        print("{\"panel\":true,\"batch\":true,\"imported\":3,\"rolledBack\":true,\"fileDenied\":true,\"networkDenied\":true,\"revoked\":true,\"boundedRestart\":true,\"safeMode\":true}")
    }
}
