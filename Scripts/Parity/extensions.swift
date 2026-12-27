import Foundation
import PolyCore
import PolyAutomation
import PolyEvaluation
import PolyExchange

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
        try await authoring(examples:examples,worker:worker,root:root)
        try host.setSafeMode(true)
        let reopened = ExtensionHost(directory:root)
        try require(reopened.safeMode && !reopened.installed.isEmpty,"Safe mode was lost.")
        try await expect(.safeMode) { _ = try await reopened.prepare(panel.id,snapshot:initial) }
        try reopened.setSafeMode(false)
        try await expect(.denied) { _ = try await reopened.prepare(panel.id,snapshot:initial) }
        print("{\"panel\":true,\"batch\":true,\"imported\":3,\"rolledBack\":true,\"fileDenied\":true,\"networkDenied\":true,\"revoked\":true,\"boundedRestart\":true,\"safeMode\":true,\"authoring\":true}")
    }

    /// API 2: geometry, materials, modifiers and exports through the real worker.
    @MainActor static func authoring(examples: URL,worker: URL,root: URL) async throws {
        let fm = FileManager.default
        // Without a directory the host keeps its catalog in memory only.
        let host = ExtensionHost(workerExecutable:worker)
        let initial = DocumentSnapshot.makeDefault()
        let selection = initial.defaultInitialSelection
        let source = initial.semanticHash()
        let history = TransactionHistory(initialSnapshot:initial)
        let output = root.appending(path:"exports")
        try fm.createDirectory(at:output,withIntermediateDirectories:false)

        func edit(_ plan: AutomationPlan) throws {
            guard let command = plan.command, history.commit(command:command).isCommitted else { throw Mismatch("Edit refused.") }
        }
        func stage(_ result: ExtensionResult,_ name: String) throws -> CollectionExportStage {
            let plan = try CollectionExportPlan(snapshot:result.stagedScene,recipe:.init(result.exports,in:result.stagedScene))
            return try plan.stage(for:output.appending(path:name),approved:plan.report.combined.requiredLossCodes)
        }
        func install(_ id: String,_ permissions: [ExtensionPermission],_ script: String,timeout: Int = 4000) throws {
            let package = try ExtensionReview(bytes:JSONSerialization.data(withJSONObject:["version":2,"id":id,"title":"Probe",
                "kind":"operation","permissions":permissions.map(\.rawValue),"timeoutMS":timeout,"controls":[],"script":script]))
            try host.install(package)
            try host.grant(id,documentID:initial.documentID,permissions:Set(permissions))
        }

        // The shipped example uses all four areas in one undoable step.
        let kit = try ExtensionReview(url:examples.appending(path:"PropKit.mpx"))
        try host.install(kit)
        try await expect(.denied) { _ = try await host.prepare(kit.id,snapshot:initial) }
        try host.grant(kit.id,documentID:initial.documentID,permissions:Set(kit.manifest.permissions))
        let result: ExtensionResult
        do { result = try await host.prepare(kit.id,snapshot:initial,selection:selection,services:.evaluated()) }
        catch { throw Mismatch("PropKit: \(error.localizedDescription) \(host.diagnostic ?? "")") }
        // A result with exports cannot be applied without writing them.
        try await expect(.export) { try host.commit(result,snapshot:initial,selection:selection) { try edit($0) } }
        // A refused edit takes its files back.
        let doomed = try stage(result,"refused")
        do {
            try host.commit(result,snapshot:initial,selection:selection,publication:doomed) { _ in throw Mismatch("refused edit") }
            throw Mismatch("Unexpected commit.")
        } catch let error as Mismatch { try require(error.errorDescription == "refused edit",error.errorDescription ?? "") }
        try require(!fm.fileExists(atPath:output.appending(path:"refused").path),"A refused edit left an export.")

        let again = try await host.prepare(kit.id,snapshot:initial,selection:selection,services:.evaluated())
        try host.commit(again,snapshot:initial,selection:selection,publication:try stage(again,"kit")) { try edit($0) }
        let edited = history.currentSnapshot
        try require(edited.objects.count == initial.objects.count+1 && edited.materials.count == initial.materials.count+2,"PropKit result mismatch.")
        try require(edited.semanticHash() == again.stagedScene.semanticHash(),"The export does not match the edited document.")
        let glb = try ExchangeRegistry.read(.glb,from:output.appending(path:"kit/finished-prop.glb"))
        try require(glb.snapshot.objects.values.filter { $0.kind.meshData != nil }.count == 2,"Exported GLB mismatch.")
        _ = try history.undo().get()
        try require(history.currentSnapshot.semanticHash() == source && history.undoCount == 0,"PropKit did not undo in one step.")

        // Buffer helpers preserve every bit, and cannot be reached from API 1.
        try install("buffers",[.read,.meshRead,.meshEdit],"""
            const o = input.objects.find(o => o.selected), m = input.meshes[o.id];
            for (const [k,t] of [["positions","f64"],["counts","u32"],["indices","u32"],["uvs","f32"]])
              if (api.encode(api.decode(m[k],t),t) !== m[k]) throw Error(k);
            for (const bad of ["AAA","AA*A","A=AA","\u{e9}AAA"]) {
              let refused = false;
              try { api.decode(bad,"u32"); } catch { refused = true; }
              if (!refused) throw Error(bad);
            }
            const p = api.decode(m.positions,"f64").map(v => v * 2);
            return {version:2,commands:[{op:"mesh.replace",id:o.id,positions:api.encode(p,"f64"),counts:m.counts,indices:m.indices,uvs:m.uvs}]};
            """)
        let scaled = try await host.prepare("buffers",snapshot:initial,selection:selection)
        host.cancel()
        guard let object = selection.activeObjectID, let id = initial.objects[object]?.kind.meshData?.meshID,
              let before = initial.meshes[id], let after = scaled.stagedScene.meshes[id] else { throw Mismatch("Missing mesh.") }
        try require(after.bounds.max == before.bounds.max * 2,"Buffer round trip mismatch.")

        // The largest permitted read stays inside the worker's memory limit.
        let dense = MeshHandle.plane(id:MeshID(),segX:210,segZ:210)
        let sheet = SceneObject(name:"Sheet",collectionID:initial.rootCollectionID,kind:.mesh(.init(meshID:dense.meshID)))
        let large = try DocumentReducer.apply(command:.addObject(object:sheet,mesh:dense),to:initial,selection:.init()).get().snapshot
        do {
            _ = try await host.prepare("buffers",snapshot:large,selection:.init(selectedObjectIDs:[sheet.id],activeObjectID:sheet.id))
        } catch { throw Mismatch("Large mesh: \(error.localizedDescription) \(host.diagnostic ?? "")") }
        host.cancel()

        // Hostile scripts. Two failures suspend a grant, so each gets its own package.
        let all: [ExtensionPermission] = [.read,.edit,.meshRead,.meshEdit,.materialEdit,.modifierEdit,.export]
        let first = "const id = input.objects.find(o => o.selected).id; "
        let hostile: [(String,[ExtensionPermission],String,ExtensionFailure)] = [
            ("undeclared",[.read,.edit],first+"return {version:2,commands:[{op:'mesh.edit',id,operation:'triangulate',target:'all'}]}",.unsupported),
            ("escape",all,"return {version:2,commands:[{op:'document.export',stem:'../../escape',format:'glb'}]}",.invalidReply),
            ("absolute",all,"return {version:2,commands:[{op:'document.export',stem:'a',format:'glb',path:'/tmp/a'}]}",.invalidReply),
            ("range",all,first+"return {version:2,commands:[{op:'object.rename',id,name:'Partial'},{op:'mesh.edit',id,operation:'inset',faces:[99],settings:{thickness:1}}]}",.invalidReply),
            ("not-a-number",all,first+"return {version:2,commands:[{op:'object.transform',id,translation:[NaN,0,0]}]}",.invalidReply),
            ("infinite",all,first+"const text = `{\"version\":2,\"commands\":[{\"op\":\"object.transform\",\"id\":\"${id}\",\"translation\":[-1e999,0,0]}]}`; JSON.stringify = () => text; return 1",.invalidReply),
            ("nan-buffer",all,first+"const m = input.meshes[id]; const p = api.decode(m.positions,'f64'); p[0] = NaN; return {version:2,commands:[{op:'mesh.replace',id,positions:api.encode(p,'f64'),counts:m.counts,indices:m.indices}]}",.invalidReply),
            ("huge",all,"return {version:2,label:'x'.repeat(9<<20),commands:[]}",.invalidReply),
            ("crash",all,first+"const commands = [{op:'object.rename',id,name:'Partial'}]; commands.push(null.op); return {version:2,commands}",.failed),
            ("hang",all,first+"const commands = [{op:'object.rename',id,name:'Partial'}]; for (;;) commands.length = 1",.time),
            ("memory",all,first+"const commands = [{op:'object.rename',id,name:'Partial'}], hold = []; for (;;) hold.push(new Float64Array(1<<17).fill(1))",.memory),
            ("files",all,"return api.readFile()",.failed)
        ]
        for (id,permissions,script,failure) in hostile {
            try install("hostile-"+id,permissions,script,timeout:failure == .time ? 500 : 4000)
            try await expect(failure) { _ = try await host.prepare("hostile-"+id,snapshot:initial,selection:selection,services:.evaluated()) }
            try require(host.activeID == nil,"\(id) left the host busy.")
        }
        try require(history.currentSnapshot.semanticHash() == source,"A hostile script changed the document.")
        let files = try fm.contentsOfDirectory(atPath:output.path)
        try require(files == ["kit"],"Unexpected files: \(files).")

        // Images reach the document only through the file a person picked.
        try install("textures",[.read,.materialEdit,.image],"""
            const id = input.objects.find(o => o.selected).id, m = input.ids[0], image = input.images[0];
            if (Object.keys(image).sort().join() !== "format,height,id,missing,name,supplied,width") throw Error();
            return {version:2,commands:[{op:"material.add",materialID:m,name:"Decal"},{op:"material.assign",id,materialID:m},
              {op:"material.texture",materialID:m,channel:"baseColor",imageID:image.id}]};
            """)
        try await expect(.image) { _ = try await host.prepare("textures",snapshot:initial,selection:selection) }
        let picture = root.appending(path:"decal.png")
        try TextureImage.white.write(to:picture)
        let decal = try await host.prepare("textures",snapshot:initial,selection:selection,images:[picture])
        try host.commit(decal,snapshot:initial,selection:selection) { try edit($0) }
        try require(history.currentSnapshot.images.count == initial.images.count+1,"The chosen image was not bound.")
    }

    private enum TextureImage {
        /// One white pixel.
        static let white = Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=")!
    }
}
