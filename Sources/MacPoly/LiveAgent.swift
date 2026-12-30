import AppKit
import Observation
import simd
import PolyCore
import PolyAutomation
import PolyMCP
import PolyMetal
import PolyStorage

/// One connected agent. It stays with one project, whichever window is in front.
@MainActor
@Observable
final class LiveAgent: Identifiable, AgentAwareHost {
    nonisolated let id: Int32
    private(set) var session: AgentSession
    private(set) weak var document: MacPolyDocument?
    /// Whether it ever worked in a project. `document` is nil both before the first one and after the person closed it.
    @ObservationIgnored private var hadProject = false
    /// The person closed its project, and it has not started or opened another since.
    var lostProject: Bool { hadProject && !(document.map { NSDocumentController.shared.documents.contains($0) } ?? false) }
    /// The agent asked for something and waits until the person lets it build.
    private(set) var isWaiting = false
    private(set) var isConnected = true
    /// It closed its connection, so nobody is there to hear an answer. Its last call may still be running.
    @ObservationIgnored private var hasLeft = false
    private(set) var lastActive = Date.now
    /// Whether the view glides along with the work.
    var follows = true
    @ObservationIgnored private var glide: Task<Void, Never>?
    var isGliding: Bool { glide != nil }
    @ObservationIgnored private var server: MacPolyMCPServer?
    @ObservationIgnored private var callsRunning = 0
    /// A call that changes the project has begun and not ended.
    @ObservationIgnored private var isChanging = false
    /// The latest script, from the question to its result.
    private(set) var script: AgentScriptRun?
    /// The project the script was written for. The answer counts for no other.
    @ObservationIgnored private weak var scriptProject: MacPolyDocument?
    nonisolated var scripts: AgentScripts? { LiveAgents.scripts }
    enum ScriptAnswer { case no, once, always }
    var approvals: ApprovedScripts { LiveAgents.approvals }

    /// How long a request waits for the person before the agent is told to use session_wait. Agents give up on slower tools.
    private static let patience: Double = 20

    init(id: Int32) {
        self.id = id
        session = AgentSession(name: "Your agent", control: .together)
    }

    func answer(_ message: String) async -> String? {
        let server = self.server ?? MacPolyMCPServer(host: self, kept: LiveAgents.kept)
        self.server = server
        return await server.handleJSONRPCMessage(message)
    }

    // MARK: What the person decides

    func pause() {
        session.pause()
        script?.isHeld = true
        refresh()
    }
    /// The project is the person's again, so a script would no longer fit it.
    func takeOver() {
        stopScript()
        session.takeOver()
        refresh()
    }
    func handBack() {
        session.handBack()
        script?.isHeld = false
        refresh()
    }
    func buildTogether() { session.buildTogether(); refresh() }

    /// Only the canvas and the caption. Panels return as soon as the person edits.
    var isQuiet: Bool { isConnected && (session.control == .watching || session.control == .paused && session.returnsTo == .watching) }
    var personMayEdit: Bool { !isConnected || session.control.personMayBuild && !runsScript }
    var asksAboutScript: Bool { script?.stage == .asking }
    var runsScript: Bool { script?.stage == .running }

    /// It has a question, a script, an edit or a bake that is not over, so the person needs its buttons and no other agent may build.
    var isBusy: Bool {
        if isChanging || script.map({ !$0.report.isOver }) ?? false { return true }
        guard let volumes = document?.editorState.volumes else { return false }
        return volumes.running != nil && volumes.starter.isAgent(self)
    }
    var hasBuiltLately: Bool { session.hasBuilt && lastActive > .now - 120 }
    /// How much the person needs the caption of this agent rather than another's.
    var claim: Int {
        if isBusy { return 3 }
        if isWaiting { return 2 }
        return hasBuiltLately || !session.control.agentMayBuild ? 1 : 0
    }

    func disconnect() {
        isConnected = false
        // What it asked for is finished all the same, and its program may come back for the answer.
        server?.callerIsGone()
        isChanging = false
        isWaiting = false
        stopScript()
        glide?.cancel()
        if let document { LiveAgents.shared.settleCaption(in: document) }
    }

    private func refresh() {
        if !session.control.agentMayBuild { glide?.cancel() }
        document?.editorState.onRequestViewportRedraw?()
    }

    // MARK: Scripts

    func allowsScripts() -> Bool { document?.editorState.preferences.agentScripts ?? UserPreferences.shared.agentScripts }

    func runScript(_ asked: AgentScript) async throws {
        lastActive = .now
        guard allowsScripts() else { throw AgentScript.areOff }
        guard !ExtensionHost.shared.safeMode else {
            throw MCPToolError(code: "SAFE_MODE", message: "MacPoly is in safe mode, so scripts cannot run.", suggestedAction: "Go on with build_steps and the other tools.")
        }
        try refuseWhileScripting()
        let project = try project()
        try refuseBesideOthers(in: project)
        guard await mayBuild(within: Self.patience) else { throw AgentSession.personInControl }
        try refuseWhileScripting()
        // The person may have closed it while the agent waited.
        guard try self.project() === project else { throw Self.projectClosed }
        // Another agent may have begun while this one waited.
        try refuseBesideOthers(in: project)
        guard isConnected else { throw Self.agentLeft }
        defer { LiveAgents.shared.settleCaption(in: project) }
        scriptProject = project
        // A tool that is open in Build Together has to end first, so the question waits for that.
        if let known = approvals.approval(for: asked), !project.editorState.hasActivePreview {
            script = AgentScriptRun(AgentScript(text: asked.text, language: asked.language, label: known.label), approved: known.permissions)
            approvals.didRun(known.id)
            return answerScript(.once)
        }
        guard !hasLeft else { throw Self.agentLeft }
        script = AgentScriptRun(asked)
        // The person may be in the agent's own window. This bounces the Dock icon once and takes nothing from them.
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
    }

    /// Only the buttons under the script lead here. No tool does.
    func answerScript(_ answer: ScriptAnswer) {
        guard let run = script, run.stage == .asking else { return }
        guard answer != .no, isConnected, !hasLeft || run.isApproved, let document, document === scriptProject, NSDocumentController.shared.documents.contains(document) else { return run.decline() }
        if answer == .always { approvals.allow(run.script, from: session.name) }
        if session.control == .paused { session.handBack() }
        let editor = document.editorState, name = session.name
        run.draftChanged = { [weak self, weak run, weak editor] in
            editor?.scriptDraft = run?.draft
            self?.followWork()
        }
        run.ended = { [weak self, weak run] report in
            if let run, report.state == .failed { self?.session.didFailScript(run.script.label) }
        }
        run.start(on: editor.committedSnapshot, selection: editor.selection, services: .traced(), libraries: LiveAgents.scripts.libraries) { [weak self, weak document] outcome in
            guard let self, let document, self.isConnected, NSDocumentController.shared.documents.contains(document) else {
                throw MCPToolError(code: "PROJECT_CLOSED", message: "The person closed the project while the script ran. Nothing was changed.")
            }
            let before = editor.committedSnapshot
            try editor.applyScript(outcome, author: name, label: "\(name): \(run.script.label)")
            let after = editor.committedSnapshot
            return (ScriptReport.changes(from: before, to: after), self.session.didRunScript(from: before, to: after, text: run.script.label))
        }
    }

    func stopScript() {
        if let script, script.stage == .running { approvals.askAgain(about: script.script) }
        script?.stop()
    }

    func scriptReport(within seconds: Double) async -> AgentScriptReport? {
        guard let run = script else { return nil }
        let limit = ContinuousClock.now + .seconds(seconds)
        while !run.report.isOver, ContinuousClock.now < limit, !Task.isCancelled {
            // The question went away with its window, so nobody can answer it.
            if lostProject { stopScript() }
            try? await Task.sleep(for: .milliseconds(100))
        }
        lastActive = .now
        return run.report
    }

    private func refuseWhileScripting() throws {
        if lostProject { stopScript() }
        guard let script, !script.report.isOver else { return }
        throw MCPToolError(code: "SCRIPT_IN_PROGRESS", message: "Your script is not over yet, so nothing else can change the project.",
                           suggestedAction: "Call script_wait. Looking at the scene still works.")
    }

    private func refuseBesideOthers(in project: MacPolyDocument) throws {
        guard let other = LiveAgents.shared.builder(in: project, besides: self) else { return }
        throw MCPToolError(code: "ANOTHER_AGENT_IS_BUILDING", message: "\(other.session.name) is building in this project.",
                           suggestedAction: "You can look at the scene. To build, start your own project with scene_new.")
    }

    // MARK: The project it works in

    private func project() throws -> MacPolyDocument {
        // The project in front may be the person's own. Only scene_new and scene_open lead to another one from here.
        guard !lostProject else {
            document = nil
            stopScript()
            session.forgetProject()
            throw Self.projectClosed
        }
        if let document {
            LiveAgents.shared.settleCaption(in: document, for: self)
            return document
        }
        // A call that starts or opens a project looks before it has one.
        guard callsRunning == 0 else { throw Self.projectClosed }
        if let front = NSApp.orderedWindows.lazy.compactMap({ $0.windowController?.document as? MacPolyDocument }).first {
            // A window the person already works in keeps its panels.
            join(front, control: front.isUntouchedStarter ? .watching : .together)
            return front
        }
        let fresh = MacPolyDocument(template: .defaultScene)
        present(fresh)
        join(fresh, control: .watching)
        return fresh
    }

    private static let projectClosed = MCPToolError(
        code: "PROJECT_CLOSED", message: "The person closed the project you were working in. Nothing was changed.",
        suggestedAction: "Ask what they want next. scene_new starts a project and scene_open opens a saved one, also one that is open in MacPoly already.")

    private static let agentLeft = MCPToolError(
        code: "AGENT_LEFT", message: "The program that sent this script closed its connection. The person was not asked, and nothing was run.",
        suggestedAction: "Keep the connection open until the script is over.")

    private func join(_ project: MacPolyDocument, control: AgentControl) {
        let old = document
        if document !== project {
            session.forgetProject()
            session.start(control)
        }
        document = project
        hadProject = true
        if let old, old !== project { LiveAgents.shared.settleCaption(in: old) }
        LiveAgents.shared.settleCaption(in: project, for: self)
        if control == .watching { project.editorState.showLitLook() }
    }

    /// Shows the window without taking the keyboard from the program the person is using.
    private func present(_ project: MacPolyDocument) {
        guard let controller = NSDocumentController.shared as? MacPolyDocumentController else { return }
        controller.addDocument(project)
        controller.presentDocument(project, forceNewWindow: true, behind: true)
    }

    // MARK: AgentAwareHost

    func identify(_ name: String) {
        session.rename(AgentSession.friendlyName(name))
        if !hadProject, LiveAgents.shared.isBack(session.name) { hadProject = true }
    }

    func agentName() -> String { session.name }
    func didStop() { session.didStop() }
    /// Never joins a project, unlike a look at the scene.
    func sceneMark() -> SceneMark? { document.map { SceneMark($0.editorState.committedSnapshot) } }

    /// Takes back a question that no one waits for any more. A script that runs goes on until the program has ended.
    func leave() {
        hasLeft = true
        if asksAboutScript { stopScript() }
        if let document { LiveAgents.shared.settleCaption(in: document) }
    }

    func begin(_ call: AgentCall) async throws {
        lastActive = .now
        if call.changesProject || call.tool == "scene_new" || call.tool == "scene_open" { try refuseWhileScripting() }
        var home: DocumentID?
        if call.tool != "scene_new", call.tool != "scene_open" {
            let project = try project()
            if call.changesProject {
                try refuseBesideOthers(in: project)
                guard await mayBuild(within: Self.patience) else { throw AgentSession.personInControl }
            }
            // The person may have closed it while the agent waited.
            let current = try self.project()
            home = current.editorState.committedSnapshot.documentID
            if call.changesProject {
                // Another agent may have begun while this one waited.
                try refuseBesideOthers(in: current)
                isChanging = true
                LiveAgents.shared.settleCaption(in: current, for: self)
            }
        }
        callsRunning += 1
        session.begin(call.text, in: home)
    }

    func end(failed: Bool) -> [String] {
        callsRunning -= 1
        if callsRunning == 0 { isChanging = false }
        lastActive = .now
        let made = session.steps.count
        let news = session.end(failed: failed)
        if session.steps.count != made, !failed { followWork() }
        return news
    }

    func say(_ text: String) -> Bool {
        lastActive = .now
        guard !lostProject else { return false }
        session.say(text)
        return true
    }

    func status() -> AgentStatus {
        guard let project = try? project() else { return AgentStatus(mayBuild: false, control: session.control, project: nil) }
        guard callsRunning == 0 else { return AgentStatus(mayBuild: session.control.agentMayBuild, control: session.control, project: project.displayName) }
        // Asking counts as looking, so the changes are told once.
        session.begin("Looking over the scene")
        session.didRead(project.editorState.committedSnapshot)
        return AgentStatus(mayBuild: session.control.agentMayBuild, control: session.control, project: project.displayName,
                           personChanged: session.end(failed: false))
    }

    func waitForControl(seconds: Double) async -> AgentStatus {
        _ = await mayBuild(within: seconds)
        lastActive = .now
        return status()
    }

    /// True as soon as the agent may build and the person is not in the middle of a drag.
    private func mayBuild(within seconds: Double) async -> Bool {
        let limit = ContinuousClock.now + .seconds(seconds)
        defer {
            isWaiting = false
            if let document { LiveAgents.shared.settleCaption(in: document) }
        }
        while !(session.control.agentMayBuild && document?.editorState.hasActivePreview != true) {
            guard ContinuousClock.now < limit, !Task.isCancelled, isConnected, !hasLeft else { return false }
            isWaiting = true
            // Whoever had the caption may be done by now, and this agent goes on only with a click there.
            if let document { LiveAgents.shared.settleCaption(in: document) }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return true
    }

    // MARK: MCPDocumentHost

    func readSnapshot() -> DocumentSnapshot {
        guard let project = try? project() else { return .makeEmpty() }
        let scene = project.editorState.committedSnapshot
        session.didRead(scene)
        return scene
    }

    /// The agent may have moved on to another project meanwhile, where this is no step.
    func didFinishBake(from before: DocumentSnapshot, to after: DocumentSnapshot, in editor: DocumentEditorState) {
        guard document?.editorState === editor else { return }
        session.didFinish(SceneChanges(from: before, to: after).headline ?? "Baked smoke", from: before, to: after)
    }

    func readSelection() -> SelectionState { document?.editorState.selection ?? SelectionState() }
    func readFileURL() -> URL? { document?.fileURL }

    func readHistorySummary() -> MCPHistorySummary {
        guard let editor = document?.editorState else {
            return MCPHistorySummary(canUndo: false, canRedo: false, undoActionName: nil, redoActionName: nil, undoCount: 0, redoCount: 0, isDirty: false)
        }
        return MCPHistorySummary(canUndo: editor.canUndo, canRedo: editor.canRedo, undoActionName: editor.undoLabel, redoActionName: editor.redoLabel,
                                 undoCount: editor.history.undoCount, redoCount: editor.history.redoCount, isDirty: editor.isDirty)
    }

    func applyCommand(_ command: DocumentCommand, label: String?) async throws
        -> (snapshot: DocumentSnapshot, selection: SelectionState, diagnostics: [DiagnosticItem]) {
        if try project().editorState.hasActivePreview { _ = await mayBuild(within: Self.patience) }
        let editor = try project().editorState
        let before = editor.committedSnapshot, chosen = editor.selection
        var name = label ?? ""
        try session.check(before) {
            switch DocumentReducer.apply(command: editor.releasing(command), to: before, selection: chosen) {
            case .success(let outcome): return outcome.snapshot
            case .failure(let error): throw error
            }
        }
        if name.isEmpty { name = session.current?.text ?? "Edit" }
        try ServedCall.current?.mayApply()
        let result = try editor.executeCommand(command, label: "\(session.name): \(name)", author: session.name,
                                               joiningPrevious: session.joinsLastStep)
        session.didApply(result.snapshot)
        // The person keeps what they had selected while both build.
        if session.control == .together, chosen.mode == .object, chosen.selectedObjectIDs.allSatisfy({ result.snapshot.objects[$0] != nil }) {
            editor.setSelectionDirectly(chosen)
        }
        return result
    }

    func undo() throws -> (snapshot: DocumentSnapshot, selection: SelectionState) {
        let editor = try project().editorState
        try session.stays(in: editor.committedSnapshot.documentID)
        try mayStep(editor.history.undoAuthor, editor.canUndo, "undo")
        try ServedCall.current?.mayApply()
        let result = try editor.performUndoThrowing()
        session.didStep(to: result.snapshot)
        return result
    }

    func redo() throws -> (snapshot: DocumentSnapshot, selection: SelectionState) {
        let editor = try project().editorState
        try session.stays(in: editor.committedSnapshot.documentID)
        try mayStep(editor.history.redoAuthor, editor.canRedo, "redo")
        try ServedCall.current?.mayApply()
        let result = try editor.performRedoThrowing()
        session.didStep(to: result.snapshot)
        return result
    }

    func readLastAction() -> (action: LastAction, canChange: Bool)? {
        guard let editor = document?.editorState, let action = editor.lastAction.action else { return nil }
        return (action, editor.adjustableAction != nil && editor.history.undoAuthor == session.name)
    }

    func changeLastAction(_ values: [(String, Double)]) throws -> LastAction {
        let editor = try project().editorState
        guard let action = editor.adjustableAction, let step = editor.lastAction.step else {
            throw PolyCoreError.invalidOperation("There is nothing to adjust. Something else changed since, or that step holds several edits. Undo it, or make a new edit.")
        }
        try mayStep(editor.history.undoAuthor, true, "change")
        session.didRead(editor.committedSnapshot)
        let next = try values.reduce(action) { try $0.setting($1.0, to: $1.1) }
        try ServedCall.current?.mayApply()
        try editor.correct(next, step: step)
        session.didApply(editor.committedSnapshot)
        return next
    }

    func repeatLastAction() async throws -> LastAction {
        let editor = try project().editorState
        guard let last = editor.lastAction.action else {
            throw PolyCoreError.invalidOperation("There is nothing to repeat yet. Add something or use a mesh tool first.")
        }
        let scene = editor.committedSnapshot
        session.didRead(scene)
        let next = try last.again(selection: editor.selection, worldMatrices: editor.currentPacket?.worldMatrices ?? [:], pivot: editor.repeatPivot)
        _ = try await applyCommand(next.command(in: scene, selection: editor.selection, at: editor.attachmentMoment), label: next.label)
        editor.lastAction.remember(next, step: editor.history.newestStep)
        return next
    }

    func readHistorySteps() -> (undo: [String], redo: [String]) { document?.editorState.history.stepLabels ?? ([], []) }

    /// Moves across the agent's own steps only, like undo and redo.
    func goToHistory(step count: Int) throws {
        let editor = try project().editorState, history = editor.history
        guard !editor.hasActivePreview else { throw PolyCoreError.invalidPreviewState("A tool is still running in the app. Try again when it is applied or cancelled.") }
        let authors = history.stepAuthors, now = history.undoCount
        let crossed = count < now ? authors.undo.suffix(now - max(0, count)) : authors.redo.prefix(count - now)
        for author in crossed { try mayStep(author, true, count < now ? "undo" : "redo") }
        guard session.control.agentMayBuild else { throw AgentSession.personInControl }
        try ServedCall.current?.mayApply()
        editor.goToHistory(step: count, byAgent: true)
        session.didStep(to: editor.committedSnapshot)
        guard history.undoCount == count else { throw PolyCoreError.invalidOperation("Stopped at step \(history.undoCount).") }
    }

    private func mayStep(_ author: String?, _ exists: Bool, _ word: String) throws {
        guard session.control.agentMayBuild else { throw AgentSession.personInControl }
        guard !exists || author == session.name else {
            throw MCPToolError(code: "NOT_YOUR_STEP", message: "The last step is the person's, so you can't \(word) it.",
                               suggestedAction: "Ask the person, or make a new edit instead.")
        }
    }

    /// A new or saved project gets a window of its own. The one the person has open stays as it is.
    func replaceDocument(snapshot: DocumentSnapshot, selection: SelectionState, fileURL: URL?) throws {
        defer { if let document { session.moves(to: document.editorState.committedSnapshot.documentID) } }
        guard let controller = NSDocumentController.shared as? MacPolyDocumentController else { return }
        try ServedCall.current?.mayApply()
        if let file = fileURL?.standardizedFileURL {
            if let open = controller.documents.lazy.compactMap({ $0 as? MacPolyDocument }).first(where: { $0.fileURL?.standardizedFileURL == file }) {
                open.windowControllers.first?.window?.orderFrontRegardless()
                return join(open, control: .together)
            }
            guard let opened = try controller.makeDocument(withContentsOf: file, ofType: MacPolyDocument.sceneTypeIdentifier) as? MacPolyDocument else { return }
            present(opened)
            return join(opened, control: .watching)
        }
        let front = NSApp.orderedWindows.lazy.compactMap { $0.windowController?.document as? MacPolyDocument }.first
        // After a loss, an untouched project in front is one that the person just started.
        if !lostProject, let front, front.isUntouchedStarter, front.editorState.agent == nil || front.editorState.agent === self {
            front.replaceDocumentForMCP(snapshot: snapshot, selection: selection, fileURL: nil)
            session.forgetProject()
            return join(front, control: .watching)
        }
        let fresh = MacPolyDocument()
        fresh.replaceDocumentForMCP(snapshot: snapshot, selection: selection, fileURL: nil)
        present(fresh)
        join(fresh, control: .watching)
    }

    func setSelection(_ selection: SelectionState) {
        guard session.control.agentMayBuild else { return }
        document?.editorState.setSelectionDirectly(selection)
    }

    func beginSave() async throws -> MCPSaveContext {
        let owner = try project()
        let editor = owner.editorState
        let snapshot = editor.committedSnapshot
        let order = editor.history.beginSave()
        session.didRead(snapshot)
        return MCPSaveContext(snapshot: snapshot, source: owner.fileURL) { @MainActor [weak owner, weak editor] result in
            guard let owner, let editor, owner.editorState === editor,
                  editor.committedSnapshot.documentID == result.documentID,
                  NSDocumentController.shared.documents.contains(where: { $0 === owner }) else { return }
            owner.recordMCPSave(result, request: order)
        }
    }

    func recordSave(_ result: PackageWriteResult) {
        guard let document, document.editorState.committedSnapshot.documentID == result.documentID else { return }
        document.recordMCPSave(result)
    }

    // MARK: Following the work

    /// Glides to keep the whole scene in view as it grows. New work moves the goal, not the start.
    func followWork() {
        guard follows, isQuiet, glide == nil, let editor = document?.editorState else { return }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || editor.preferences.effectiveReduceMotion
        glide = Task { [weak self, weak editor] in
            defer { self?.glide = nil }
            var last = Date.now, settled = 0, cost = Duration.zero
            var seen: UUID?, pieces = [BoundingBox3d]()
            // Stays a little after arriving, because shapes appear a moment after their step.
            while settled < 60 {
                // A heavy scene gets fewer pictures on the way, so that the app stays free for the work itself.
                try? await Task.sleep(for: max(.milliseconds(16), cost * 2))
                guard !Task.isCancelled, let self, self.follows, self.isQuiet, let editor else { return }
                let now = Date.now, part = still ? 1 : 1 - exp(-now.timeIntervalSince(last) * 2.6)
                last = now
                // Shapes shown coarser during the glide have other sizes, and would move the goal back and forth.
                if let packet = editor.currentPacket, packet.quality != .interactive, packet.packetIdentity != seen {
                    seen = packet.packetIdentity
                    let all = packet.instances.filter(\.viewportVisible).map(\.worldBounds), subject = BoundingBox3d.subject(of: all)
                    pieces = all.filter { $0.isValid && all.count <= 2000 && subject.union($0) == subject }
                    if pieces.isEmpty, subject.isValid { pieces = [subject] }
                }
                guard !pieces.isEmpty else { settled += 1; continue }
                var camera = editor.editorCamera
                let goal = camera.watching(pieces, aspectRatio: editor.viewportAspectRatio)
                let away = simd_distance(camera.target, goal.target) + abs(camera.distance - goal.distance)
                guard away > goal.distance * 0.002 || camera.activeSceneCameraID != nil else { settled += 1; continue }
                settled = 0
                camera.activeSceneCameraID = nil
                camera.target += (goal.target - camera.target) * part
                camera.distance += (goal.distance - camera.distance) * part
                camera.orthoWidth += (goal.orthoWidth - camera.orthoWidth) * part
                editor.editorCamera = camera
                // The picture keeps the camera it was made with, so moving needs a new one. Playback makes its own.
                guard !editor.isPlaying else { continue }
                cost = ContinuousClock().measure { editor.reevaluateNavigation(lastPresentation: nil) }
            }
        }
    }

    /// The person looks around, so the view is theirs until they ask to follow again.
    func personMovedView() {
        guard isQuiet else { return }
        follows = false
    }
}

extension EditorCameraState {
    /// Looks from the same side and fits every piece closely, above the caption at the bottom.
    func watching(_ pieces: [BoundingBox3d], aspectRatio: Double) -> EditorCameraState {
        var camera = self
        let bounds = pieces.reduce(BoundingBox3d.empty) { $0.union($1) }
        camera.frame(bounds: bounds, aspectRatio: aspectRatio)
        guard !isOrthographic else { return camera }
        let aspect = max(aspectRatio, 0.2)
        let across = tan(CameraMath.horizontalFOVRadians(focalLengthMM: focalLengthMM) / 2)
        let upward = tan(CameraMath.verticalFOVRadians(focalLengthMM: focalLengthMM, aspectRatio: aspect) / 2)
        let toward = SIMD3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
        let right = SIMD3(cos(yaw), 0, -sin(yaw)), up = simd_cross(toward, right)
        // Every corner as steps to the right, up and toward the camera from the middle.
        let corners = pieces.flatMap { piece in
            (0..<8).map { index in
                let corner = SIMD3(index & 1 == 0 ? piece.min.x : piece.max.x, index & 2 == 0 ? piece.min.y : piece.max.y, index & 4 == 0 ? piece.min.z : piece.max.z) - bounds.center
                return SIMD3(simd_dot(corner, right), simd_dot(corner, up), simd_dot(corner, toward))
            }
        }
        // The caption covers about a fifth of the height.
        let wide = across / 1.12, tall = upward * 0.8 / 1.12
        /// The place along one axis that needs the least distance, and that distance.
        func fit(_ axis: Int, _ slope: Double) -> (middle: Double, distance: Double) {
            let high = corners.map { $0[axis] + $0.z * slope }.max() ?? 0, low = corners.map { $0[axis] - $0.z * slope }.min() ?? 0
            return ((high + low) / 2, (high - low) / 2 / slope)
        }
        let x = fit(0, wide), y = fit(1, tall)
        // One small piece alone should not fill the window.
        camera.distance = min(max(x.distance, y.distance, 0.5 / tall, Self.minDistance), Self.maxDistance)
        camera.target = bounds.center + right * x.middle + up * (y.middle - camera.distance * upward * 0.16)
        return camera
    }
}

/// Every agent connected to the app.
@MainActor
@Observable
final class LiveAgents {
    static let shared = LiveAgents()
    nonisolated static let scripts: AgentScripts = {
        let resources = Bundle.main.resourceURL ?? Bundle.main.bundleURL
        return AgentScripts(libraries: resources.appending(path: "Scripting"), examples: resources.appending(path: "Examples/Scripting"))
    }()
    /// Shared, so that an agent whose program started again still gets the answer it missed.
    nonisolated static let kept = KeptWork()
    static let approvals = ApprovedScripts(defaults: UserPreferences.shared.defaults)
    private(set) var all: [LiveAgent] = []
    @ObservationIgnored private var exits: [Int32: any DispatchSourceProcess] = [:]
    /// Agents that left lately, with their project. Their program may only be starting again.
    @ObservationIgnored private var left: [(name: String, project: () -> MacPolyDocument?, at: Date)] = []

    /// One agent for each connected program, gone when that program ends.
    func agent(for process: Int32) -> LiveAgent {
        if let known = all.first(where: { $0.id == process }) { return known }
        let agent = LiveAgent(id: process)
        all.append(agent)
        let exit = DispatchSource.makeProcessSource(identifier: process, eventMask: .exit, queue: .main)
        exit.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.remove(process) } }
        exit.activate()
        exits[process] = exit
        return agent
    }

    func known(_ process: Int32) -> LiveAgent? { all.first { $0.id == process } }

    private func remove(_ process: Int32) {
        exits.removeValue(forKey: process)?.cancel()
        if let agent = all.first(where: { $0.id == process }) {
            if agent.document != nil || agent.lostProject { left.append((agent.session.name, { [weak project = agent.document] in project }, .now)) }
            agent.disconnect()
        }
        all.removeAll { $0.id == process }
    }

    /// Whether an agent of this name left in the last ten minutes and the person closed its project.
    func isBack(_ name: String) -> Bool {
        left.removeAll { $0.at < .now - 600 }
        guard let index = left.lastIndex(where: { entry in
            entry.name == name && !(entry.project().map { NSDocumentController.shared.documents.contains($0) } ?? false)
        }) else { return false }
        left.remove(at: index)
        return true
    }

    func disconnectAll() { for agent in all { remove(agent.id) } }

    /// Gives the caption under the canvas to the agent whose buttons the person needs most. The one that has it keeps it
    /// against an equal, and among agents that only look, the one that asked last gets it.
    func settleCaption(in project: MacPolyDocument, for asking: LiveAgent? = nil) {
        let editor = project.editorState, holder = editor.agent
        var next: LiveAgent?
        for agent in [holder, asking].compactMap({ $0 }) + all where agent.isConnected && agent.document === project {
            guard let best = next else { next = agent; continue }
            if agent.claim > best.claim || agent === asking && best.claim == 0 { next = agent }
        }
        if next !== holder { editor.agent = next }
    }

    /// Another agent that is not done in this project, or changed it lately.
    func builder(in project: MacPolyDocument, besides agent: LiveAgent) -> LiveAgent? {
        all.first { $0 !== agent && $0.document === project && ($0.isBusy || $0.hasBuiltLately) }
    }
}
