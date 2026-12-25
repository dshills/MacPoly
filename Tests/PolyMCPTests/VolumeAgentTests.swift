import PolyCore
import PolyEvaluation
@testable import PolyMCP
import PolyStorage
import Synchronization
import XCTest

/// An agent and a person bake in one window. The controller of the panel, the tools and the connection are the real ones.
/// Only the window and the solver are stand-ins.
@MainActor
final class VolumeAgentTests: XCTestCase {
    /// An agent as the app keeps it, with the same rules about whose turn it is.
    @MainActor
    private final class Agent: VolumeBakeAgent {
        var session = AgentSession(name: "Claude", control: .together), isConnected = true
        var bakeName: String { session.name }
        var bakeTurn: VolumeBakeTurn { session.control.agentMayBuild ? .now : isConnected ? .later : .never }
        func storeBake(_ command: DocumentCommand, in host: some VolumeHost) -> Bool {
            guard let window = host as? Window, window.history.commit(command: command).isCommitted else { return false }
            window.history.creditLastStep(to: session.name, label: "Bake", joiningPrevious: false)
            return true
        }
    }

    /// A window as the panel and the tools see it.
    @MainActor
    private final class Window: VolumeHost, VolumeBakeHost {
        let history: TransactionHistory
        let volumes = VolumeController()
        let agent = Agent()
        var isOpen = true, played: Int?
        init(_ snapshot: DocumentSnapshot) { history = TransactionHistory(initialSnapshot: snapshot) }

        func close() {
            isOpen = false
            volumes.close()
        }

        nonisolated var volumeBakes: any VolumeBakeRunner {
            VolumeAgentBakes(agent: agent) { [weak self] id in
                guard let self, isOpen, history.committedSnapshot.documentID == id else { return nil }
                return (volumes, self)
            }
        }

        var volumeDocument: DocumentSnapshot { history.committedSnapshot }
        var isVolumeBlocked: Bool { history.hasActivePreview }
        let volumeFrame = 0
        var mayStoreVolume: Bool { !agent.isConnected || agent.session.control.personMayBuild }
        func applyVolume(_ command: DocumentCommand) -> Bool { history.commit(command: command).isCommitted }
        func isWatchingVolume(_ id: ObjectID) -> Bool { true }
        func playVolume(from frame: Int) { played = frame }
        func beginVolumePreview(label: String) -> Bool { if case .success = history.beginPreview(label: label) { true } else { false } }
        func updateVolumePreview(_ command: DocumentCommand) -> String? { nil }
        func commitVolumePreview() -> Bool { history.commitPreview().isCommitted }
        func cancelVolumePreview() { history.cancelPreview() }

        func readSnapshot() async -> DocumentSnapshot { history.committedSnapshot }
        func readSelection() async -> SelectionState { history.currentSelection }
        func readFileURL() async -> URL? { nil }
        func readHistorySummary() async -> MCPHistorySummary {
            .init(canUndo: history.canUndo, canRedo: history.canRedo, undoActionName: nil, redoActionName: nil, undoCount: history.undoCount, redoCount: 0, isDirty: true)
        }
        func applyCommand(_ command: DocumentCommand, label: String?) async throws -> (snapshot: DocumentSnapshot, selection: SelectionState, diagnostics: [DiagnosticItem]) {
            switch history.commit(command: command, policy: .warn) {
            case .committed(_, _, let outcome): return (outcome.snapshot, outcome.selection, outcome.diagnostics)
            case .requiresConfirmation(let warning): throw PolyCoreError.invalidOperation(warning.message)
            case .failed(let error): throw error
            }
        }
        func undo() async throws -> (snapshot: DocumentSnapshot, selection: SelectionState) { throw PolyCoreError.invalidOperation("") }
        func redo() async throws -> (snapshot: DocumentSnapshot, selection: SelectionState) { throw PolyCoreError.invalidOperation("") }
        func replaceDocument(snapshot: DocumentSnapshot, selection: SelectionState, fileURL: URL?) async throws {}
        func setSelection(_ selection: SelectionState) async {}
        func recordSave(_ result: PackageWriteResult) async {}
    }

    /// Lets a test decide when the solver goes on, and tells when it has stopped.
    private final class Solver: Sendable {
        private let state = Mutex((isOpen: false, started: 0, ended: 0))
        func release() { state.withLock { $0.isOpen = true } }
        var isWorking: Bool { state.withLock { $0.started > $0.ended } }
        var started: Int { state.withLock { $0.started } }

        var service: VolumeService {
            VolumeService(status: { _, snapshot in snapshot.volumeBakes.isEmpty ? .neverBaked : .current }, problems: { _, _ in [] }) { [self] _, _, progress in
                state.withLock { $0.started += 1 }
                defer { state.withLock { $0.ended += 1 } }
                progress(0.25)
                while !state.withLock({ $0.isOpen }) {
                    try Task.checkCancellation()
                    Thread.sleep(forTimeInterval: 0.002)
                }
                return try .synthetic(dimensions: [8, 8, 8], startFrame: 3) { _, _ in (1, 0, 0) }
            }
        }
    }

    private func document() throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube(), pot = SceneObject(name: "Pot", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        doc = try DocumentReducer.apply(command: .addObject(object: pot, mesh: mesh), to: doc, selection: .init()).get().snapshot
        for name in ["Smoke", "Steam"] {
            var volume = SceneVolume(kind: .smoke)
            volume.simulation?.emitters = [GasEmitter(objectID: pot.id, for: .smoke)]
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .empty, volume: volume)
            doc = try DocumentReducer.apply(command: .addObject(object: object, mesh: nil), to: doc, selection: .init()).get().snapshot
        }
        return doc
    }

    private struct Stage {
        let window: Window, solver: Solver, tools: MCPToolRegistry
        let smoke: ObjectID, steam: ObjectID
    }

    private func stage() throws -> Stage {
        let doc = try document(), window = Window(doc), solver = Solver()
        window.volumes.engine = solver.service
        var tools = MCPToolRegistry(host: window, renderEngine: MCPRenderEngine())
        tools.volumes = solver.service
        func id(_ name: String) throws -> ObjectID { try XCTUnwrap(doc.objects.values.first { $0.name == name }?.id) }
        return Stage(window: window, solver: solver, tools: tools, smoke: try id("Smoke"), steam: try id("Steam"))
    }

    private func bake(_ tools: MCPToolRegistry, _ action: String, _ name: String = "Smoke", wait: Bool? = nil) async -> String {
        var settings: [String: JSONValue] = ["action": .string(action), "object": .string(name)]
        settings["wait"] = wait.map { .bool($0) }
        let reply = await tools.callTool(name: "volume_bake", arguments: settings)
        return (reply.isError ? "ERROR " : "") + (reply.content.first?.jsonValue.objectValue?["text"]?.stringValue ?? "")
    }

    /// The entry of the volume in an answer.
    private func entry(_ answer: String, file: StaticString = #filePath, line: UInt = #line) throws -> [String: JSONValue] {
        XCTAssertFalse(answer.hasPrefix("ERROR"), answer, file: file, line: line)
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(answer.utf8))
        return try XCTUnwrap(value.objectValue?["volumes"]?.arrayValue?.first?.objectValue, file: file, line: line)
    }

    private func wait(_ what: String, file: StaticString = #filePath, line: UInt = #line, until done: () async -> Bool) async throws {
        for _ in 0..<1000 {
            if await done() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for \(what)", file: file, line: line)
    }

    // MARK: - In the window

    func testThePersonSeesAnAgentsBakeAndCancelsIt() async throws {
        let stage = try stage(), volumes = stage.window.volumes, tools = stage.tools
        for waits in [true, false] {
            let answer = Task { await bake(tools, "run", wait: waits ? nil : false) }
            try await wait("the progress") { volumes.progress == 0.25 }
            XCTAssertEqual(volumes.running, stage.smoke)
            XCTAssertEqual(volumes.starter.agentName, "Claude", "The card says who started it.")
            XCTAssertEqual(volumes.state(of: stage.smoke, in: stage.window.volumeDocument), .running(0.25))
            let status = try entry(await bake(tools, "status"))
            XCTAssertEqual(status["running"], .object(["progress": .double(0.25), "startedBy": .string("agent")]))
            volumes.cancel()
            let said = await answer.value
            if waits { XCTAssertTrue(said.contains("CANCELLED") && said.contains("Nothing changed"), said) } else { XCTAssertNotNil(try entry(said)["running"]) }
            try await wait("the solver to stop") { !stage.solver.isWorking }
            let after = try entry(await bake(tools, "status"))
            XCTAssertNil(after["running"])
            XCTAssertNil(after["failure"], "A cancel is no failure.")
        }
        XCTAssertTrue(stage.window.volumeDocument.volumeBakes.isEmpty)
        XCTAssertEqual(stage.window.history.undoCount, 0)
    }

    func testAnAgentsBakeIsStoredInOneUndoStepAndDoesNotPlay() async throws {
        let stage = try stage(), tools = stage.tools
        stage.solver.release()
        let baked = try entry(await bake(tools, "run"))
        XCTAssertEqual(baked["bake"]?.objectValue?["startFrame"], .int(3))
        XCTAssertNil(baked["running"], "The answer is the same as before when the caller waits.")
        XCTAssertEqual(stage.window.history.undoCount, 1)
        XCTAssertEqual(stage.window.history.undoAuthor, "Claude", "Undo names the agent.")
        XCTAssertNil(stage.window.played, "The person keeps the frame they look at.")
        XCTAssertFalse(stage.window.volumes.isRunning)
        stage.window.volumes.bake(stage.smoke, in: stage.window)
        try await wait("the person's bake") { stage.window.played == 3 }
        XCTAssertNil(stage.window.volumes.starter.agentName)
    }

    func testOneSideCannotStartWhileTheOtherBakes() async throws {
        let stage = try stage(), volumes = stage.window.volumes, tools = stage.tools
        volumes.bake(stage.steam, in: stage.window)
        for name in ["Smoke", "Steam"] {
            let refused = await bake(tools, "run", name)
            XCTAssertTrue(refused.contains("BAKE_RUNNING") && refused.contains("‘Steam’") && refused.contains("started by the person"), refused)
        }
        let kept = await bake(tools, "cancel", "Steam")
        XCTAssertTrue(kept.contains("STARTED_BY_PERSON"), kept)
        XCTAssertEqual(volumes.running, stage.steam)
        let status = try entry(await bake(tools, "status", "Steam"))
        XCTAssertEqual(status["running"]?.objectValue?["startedBy"], .string("person"))
        volumes.cancel()

        _ = try entry(await bake(tools, "run", wait: false))
        volumes.bake(stage.steam, in: stage.window)
        XCTAssertEqual(volumes.running, stage.smoke, "The panel leaves the agent's bake alone.")
        XCTAssertEqual(volumes.starter.agentName, "Claude")
        let idle = await bake(tools, "cancel", "Steam")
        XCTAssertTrue(idle.contains("NOT_RUNNING"), idle)
        let stopped = try entry(await bake(tools, "cancel"))
        XCTAssertNil(stopped["running"])
        XCTAssertFalse(volumes.isRunning)
        try await wait("the solver to stop") { !stage.solver.isWorking }
        XCTAssertTrue(stage.window.volumeDocument.volumeBakes.isEmpty)
    }

    func testClosingTheProjectStopsAnAgentsBake() async throws {
        for waits in [true, false] {
            let stage = try stage(), tools = stage.tools
            let answer = Task { await bake(tools, "run", wait: waits) }
            try await wait("the bake") { stage.solver.isWorking }
            stage.window.close()
            let said = await answer.value
            if waits { XCTAssertTrue(said.contains("CANCELLED"), said) }
            try await wait("the solver to stop") { !stage.solver.isWorking }
            stage.solver.release()
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertTrue(stage.window.volumeDocument.volumeBakes.isEmpty)
        }
    }

    /// The agent asks for a bake through the socket and hangs up. The bake goes on, and the person still sees it.
    func testABakeOutlivesTheConnectionThatStartedIt() async throws {
        let path = "/tmp/mp-mcp-\(UUID().uuidString.prefix(8).lowercased()).sock"
        for isCancelled in [false, true] {
            let stage = try stage(), volumes = stage.window.volumes, server = MacPolyMCPServer(host: stage.window)
            let bridge = MCPLiveBridgeServer(socketPath: path) { await server.handleJSONRPCMessage($0) }
            try bridge.start()
            defer { bridge.stop() }
            let request = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"volume_bake","arguments":{"action":"run","object":"Smoke","wait":false}}}"#
            // Each request has a connection of its own, which is closed when this returns.
            let reply = try await Task.detached { try MCPLiveBridgeClient(socketPath: path).sendRequest(request) }.value
            XCTAssertTrue(reply?.contains("startedBy") == true, reply ?? "")
            await Task.detached { bridge.stop() }.value
            try await wait("the progress") { volumes.progress == 0.25 }
            XCTAssertEqual(volumes.running, stage.smoke)
            XCTAssertEqual(volumes.starter.agentName, "Claude")
            if isCancelled { volumes.cancel() } else { stage.solver.release() }
            try await wait("the end") { !volumes.isRunning && !stage.solver.isWorking }
            XCTAssertEqual(stage.window.volumeDocument.volumeBakes[stage.smoke] == nil, isCancelled)
        }
    }

    func testAChangedProjectKeepsABakeOnlyWhenNobodyWaitsForIt() async throws {
        for waits in [true, false] {
            let stage = try stage(), tools = stage.tools
            let answer = Task { await bake(tools, "run", wait: waits) }
            try await wait("the bake") { stage.solver.isWorking }
            var volume = try XCTUnwrap(stage.window.volumeDocument.objects[stage.smoke]?.volume)
            volume.look.density = 9
            XCTAssertTrue(stage.window.applyVolume(.setVolume(objectID: stage.smoke, volume)))
            stage.solver.release()
            let said = await answer.value
            XCTAssertEqual(said.contains("DOCUMENT_CHANGED"), waits, said)
            try await wait("the end") { !stage.window.volumes.isRunning }
            XCTAssertEqual(stage.window.volumeDocument.volumeBakes[stage.smoke] == nil, waits)
            let failure = try entry(await bake(tools, "status"))["failure"]?.stringValue
            XCTAssertEqual(failure?.contains("project changed"), waits ? true : nil, "The person can read why nothing was kept.")
        }
    }

    // MARK: - Pause and take over

    /// Nothing changes while the person has control. A finished bake waits, and is kept when the agent may go on.
    func testAPausedAgentsBakeWaitsForThePerson() async throws {
        for (control, waits) in [(AgentControl.paused, false), (.yours, false), (.yours, true)] {
            let stage = try stage(), window = stage.window, volumes = window.volumes, tools = stage.tools
            volumes.patience = .milliseconds(150)
            let answer = Task { await bake(tools, "run", wait: waits) }
            try await wait("the bake") { stage.solver.isWorking }
            if control == .paused { window.agent.session.pause() } else { window.agent.session.takeOver() }
            stage.solver.release()
            try await wait("the hold") { volumes.isHeld }
            let status = try entry(await bake(tools, "status"))
            XCTAssertEqual(status["running"]?.objectValue?["waitsForPerson"], .bool(true))
            let said = await answer.value
            if waits { XCTAssertTrue(said.contains("PERSON_IN_CONTROL") && said.contains("session_wait"), said) }
            // What the person does meanwhile stays, and the bake says that it is out of date.
            var volume = try XCTUnwrap(window.volumeDocument.objects[stage.smoke]?.volume)
            volume.look.density = 9
            XCTAssertTrue(window.applyVolume(.setVolume(objectID: stage.smoke, volume)))
            try await Task.sleep(for: .milliseconds(250))
            XCTAssertTrue(window.volumeDocument.volumeBakes.isEmpty)
            window.agent.session.handBack()
            try await wait("the bake to be stored") { !volumes.isRunning }
            XCTAssertNotNil(window.volumeDocument.volumeBakes[stage.smoke])
            XCTAssertEqual(window.volumeDocument.objects[stage.smoke]?.volume?.look.density, 9)
            XCTAssertFalse(volumes.isHeld)
        }
    }

    func testAHeldBakeCanBeCancelled() async throws {
        let stage = try stage(), window = stage.window, volumes = window.volumes
        _ = try entry(await bake(stage.tools, "run", wait: false))
        window.agent.session.takeOver()
        stage.solver.release()
        try await wait("the hold") { volumes.isHeld }
        volumes.cancel()
        XCTAssertFalse(volumes.isRunning || volumes.isHeld)
        XCTAssertTrue(window.volumeDocument.volumeBakes.isEmpty)
        XCTAssertNil(volumes.offer(of: stage.smoke, in: window.volumeDocument))
    }

    /// A paused agent leaves its finished bake behind. The person uses it as their own step, or throws it away.
    func testThePersonDecidesAboutTheBakeOfAnAgentThatLeft() async throws {
        for (uses, changes) in [(true, false), (true, true), (false, false)] {
            let stage = try stage(), window = stage.window, volumes = window.volumes, smoke = stage.smoke
            let made = volumes.engine, density = window.volumeDocument.objects[smoke]?.volume?.look.density
            // Any other density stands for settings that need a new bake.
            volumes.engine = VolumeService(status: { id, doc in
                doc.volumeBakes[id] == nil ? .neverBaked : doc.objects[id]?.volume?.look.density == density ? .current : .outOfDate
            }, problems: made.problems, bake: made.bake)
            _ = try entry(await bake(stage.tools, "run", wait: false))
            window.agent.session.takeOver()
            stage.solver.release()
            try await wait("the hold") { volumes.isHeld }
            window.agent.isConnected = false
            try await wait("the offer") { volumes.offer(of: smoke, in: window.volumeDocument) != nil }
            XCTAssertFalse(volumes.isRunning || volumes.isHeld)
            XCTAssertTrue(window.volumeDocument.volumeBakes.isEmpty)
            XCTAssertEqual(volumes.offer(of: smoke, in: window.volumeDocument)?.agentName, "Claude")
            if changes {
                var volume = try XCTUnwrap(window.volumeDocument.objects[smoke]?.volume)
                volume.look.density = 9
                XCTAssertTrue(window.applyVolume(.setVolume(objectID: smoke, volume)))
                volumes.refresh(from: window, after: .zero)
                try await wait("the card to say so") { volumes.offer(of: smoke, in: window.volumeDocument)?.isOutOfDate == true }
            }
            let steps = window.history.undoCount
            if uses { volumes.useOffer(of: smoke, in: window) } else { volumes.discardOffer(of: smoke) }
            XCTAssertNil(volumes.offer(of: smoke, in: window.volumeDocument))
            XCTAssertEqual(window.volumeDocument.volumeBakes[smoke] != nil, uses)
            XCTAssertEqual(window.history.undoCount, steps + (uses ? 1 : 0))
            XCTAssertNil(window.history.undoAuthor, "It is the person's own step.")
            if changes { try await wait("the status") { volumes.state(of: smoke, in: window.volumeDocument) == .outOfDate } }
        }
    }

    /// The person started a bake and then let the agent build alone.
    func testAPersonsBakeWaitsWhileTheyOnlyWatch() async throws {
        let stage = try stage(), window = stage.window
        window.agent.session.start(.watching)
        window.volumes.bake(stage.smoke, in: window)
        stage.solver.release()
        try await wait("the hold") { window.volumes.isHeld }
        XCTAssertTrue(window.volumeDocument.volumeBakes.isEmpty)
        window.agent.session.takeOver()
        try await wait("the bake to be stored") { !window.volumes.isRunning }
        XCTAssertNotNil(window.volumeDocument.volumeBakes[stage.smoke])
        XCTAssertNil(window.history.undoAuthor)
    }

    func testOnlyTheAgentThatStartedABakeCancelsIt() async throws {
        let stage = try stage(), window = stage.window, volumes = window.volumes, other = Agent()
        other.session.rename("Codex")
        volumes.bake(stage.smoke, in: window, by: .agent(other))
        let refused = await bake(stage.tools, "cancel")
        XCTAssertTrue(refused.contains("Codex") && refused.contains("ANOTHER_AGENT"), refused)
        let second = await bake(stage.tools, "run", "Steam")
        XCTAssertTrue(second.contains("started by Codex"), second)
        XCTAssertEqual(volumes.running, stage.smoke)
        volumes.cancel()
    }

    // MARK: - Without a window

    func testABackgroundBakeWithoutAWindow() async throws {
        let solver = Solver(), host = InMemoryMCPDocumentHost(initialSnapshot: try document())
        var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        tools.volumes = solver.service
        let idle = await bake(tools, "cancel")
        XCTAssertTrue(idle.contains("NOT_RUNNING"), idle)
        let begun = try entry(await bake(tools, "run", wait: false))
        XCTAssertEqual(begun["running"]?.objectValue?["startedBy"], .string("agent"))
        try await wait("the progress") {
            (try? entry(await bake(tools, "status")))?["running"]?.objectValue?["progress"]?.doubleValue == 0.25
        }
        let second = await bake(tools, "run", "Steam")
        XCTAssertTrue(second.contains("BAKE_RUNNING") && second.contains("‘Smoke’"), second)
        let stopped = try entry(await bake(tools, "cancel"))
        XCTAssertNil(stopped["running"])
        XCTAssertFalse(solver.isWorking, "Cancel answers when the solver has stopped.")

        let waiting = Task { await bake(tools, "run") }
        try await wait("the bake") { solver.isWorking }
        _ = try entry(await bake(tools, "cancel"))
        let said = await waiting.value
        XCTAssertTrue(said.contains("CANCELLED"), said)
        var scene = await host.readSnapshot()
        XCTAssertTrue(scene.volumeBakes.isEmpty)

        // Another project takes the place of this one.
        _ = try entry(await bake(tools, "run", wait: false))
        try await host.replaceDocument(snapshot: .makeEmpty(), selection: .init(), fileURL: nil)
        try await wait("the solver to stop") { !solver.isWorking }
        try await host.replaceDocument(snapshot: try document(), selection: .init(), fileURL: nil)
        solver.release()
        _ = try entry(await bake(tools, "run", wait: false))
        try await wait("the bake") { await host.readSnapshot().volumeBakes.count == 1 }
        scene = await host.readSnapshot()
        XCTAssertEqual(scene.volumeBakes.values.first?.startFrame, 3)
        let wrong = await bake(tools, "status", wait: true)
        XCTAssertTrue(wrong.contains("'wait' is for run"), wrong)
    }
}
