import XCTest
import PolyCore
@testable import PolyMCP

final class AgentSessionTests: XCTestCase {
    private var history = TransactionHistory(initialSnapshot: .makeDefault())
    private var session = AgentSession(name: "Claude", control: .watching)

    override func setUp() {
        history = TransactionHistory(initialSnapshot: .makeDefault())
        session = AgentSession(name: "Claude", control: .watching)
    }

    private var scene: DocumentSnapshot { history.committedSnapshot }
    private func object(_ name: String) throws -> SceneObject { try XCTUnwrap(scene.objects.values.first { $0.name == name }) }

    private func move(_ name: String, to x: Double) throws -> DocumentCommand {
        var place = try object(name).transform
        place.translation.x = x
        return .setTransform(objectID: try object(name).id, transform: place)
    }

    private func person(_ command: DocumentCommand) { XCTAssertTrue(history.commit(command: command).isCommitted) }

    /// What a host does for one edit of a tool call.
    private func agentEdit(_ command: DocumentCommand, label: String = "Edit") throws {
        guard case .success(let outcome) = DocumentReducer.apply(command: command, to: scene, selection: history.currentSelection,
                                                                 nextRevision: scene.revision + 1) else { return XCTFail("The edit is not valid.") }
        try session.check(scene) { outcome.snapshot }
        XCTAssertTrue(history.commit(command: command).isCommitted)
        history.creditLastStep(to: session.name, label: "\(session.name): \(label)", joiningPrevious: session.joinsLastStep)
        session.didApply(scene)
    }

    private func call(_ commands: DocumentCommand...) throws -> [String] {
        session.begin("Working")
        session.didRead(scene)
        do { for command in commands { try agentEdit(command) } } catch {
            _ = session.end(failed: true)
            throw error
        }
        return session.end(failed: false)
    }

    private func assertRefused(_ code: String, _ work: () throws -> Void, line: UInt = #line) {
        let before = scene.revision
        XCTAssertThrowsError(try work(), line: line) { XCTAssertEqual(($0 as? MCPToolError)?.code, code, line: line) }
        XCTAssertEqual(scene.revision, before, "A refused edit changed the project.", line: line)
    }

    func testWhoMayBuildInEachState() {
        for (state, agent, person) in [(AgentControl.watching, true, false), (.together, true, true), (.paused, false, false), (.yours, false, true)] {
            XCTAssertEqual(state.agentMayBuild, agent)
            XCTAssertEqual(state.personMayBuild, person)
        }
    }

    func testControlReturnsToTheStateBefore() {
        for start in [AgentControl.watching, .together] {
            var session = AgentSession(name: "Codex", control: start)
            session.pause()
            XCTAssertEqual(session.control, .paused)
            session.takeOver()
            XCTAssertEqual(session.control, .yours)
            session.pause()
            XCTAssertEqual(session.control, .yours, "The agent is already waiting.")
            session.handBack()
            XCTAssertEqual(session.control, start)
        }
        session.takeOver()
        session.buildTogether()
        XCTAssertEqual(session.control, .together)
    }

    func testAgentWaitsWhilePausedOrTakenOver() throws {
        let edit = try move("Cube", to: 2)
        session.pause()
        assertRefused("PERSON_IN_CONTROL") { _ = try call(edit) }
        session.takeOver()
        assertRefused("PERSON_IN_CONTROL") { _ = try call(edit) }
        session.handBack()
        XCTAssertEqual(try call(edit), [])
        XCTAssertEqual(try object("Cube").transform.translation.x, 2)
    }

    func testAgentHearsWhatThePersonDid() throws {
        _ = try call(try move("Cube", to: 2))
        person(try move("Camera", to: 9))
        XCTAssertEqual(try call(try move("Cube", to: 3)), ["Moved Camera"], "Another object is not in the way.")
        XCTAssertEqual(try call(try move("Cube", to: 4)), [], "News is told once.")
    }

    func testSameThingIsRefusedOnceThenGoesThrough() throws {
        _ = try call(try move("Cube", to: 2))
        person(try move("Cube", to: 7))
        assertRefused("PERSON_CHANGED_THIS") { _ = try call(try move("Cube", to: 3)) }
        XCTAssertEqual(try object("Cube").transform.translation.x, 7)
        _ = try call(try move("Cube", to: 3))
        XCTAssertEqual(try object("Cube").transform.translation.x, 3)
    }

    func testChangeDuringACallIsRefused() throws {
        session.begin("Moving Cube")
        session.didRead(scene)
        person(try move("Cube", to: 7))
        assertRefused("PROJECT_CHANGED") { try agentEdit(try move("Cube", to: 3)) }
        XCTAssertEqual(session.end(failed: true), ["Moved Cube"])
    }

    /// A long bake ends after its call. It is the agent's step, and what the person did before it is still told.
    func testWorkThatEndsLaterIsAStepAndNotNews() throws {
        func finish(_ x: Double) throws {
            let before = scene
            person(try move("Camera", to: x))
            session.didFinish("Baked Smoke", from: before, to: scene)
        }
        _ = try call()
        try finish(1)
        XCTAssertEqual(session.steps.last?.text, "Baked Smoke")
        XCTAssertTrue(session.hasBuilt)
        XCTAssertEqual(try call(try move("Camera", to: 2)), [], "The agent's own work is no news.")
        person(try move("Cube", to: 7))
        try finish(3)
        XCTAssertEqual(try call(), ["Moved Cube"])
        XCTAssertEqual(try call(), [])

        // While another call runs, its plan stays good, unless the person changed something as well.
        session.begin("Moving Cube")
        session.didRead(scene)
        try finish(4)
        XCTAssertNoThrow(try agentEdit(try move("Cube", to: 8)))
        XCTAssertEqual(session.end(failed: false), [])
        session.begin("Moving Cube")
        session.didRead(scene)
        person(try move("Cube", to: 9))
        try finish(5)
        assertRefused("PROJECT_CHANGED") { try agentEdit(try move("Cube", to: 3)) }
        _ = session.end(failed: true)
    }

    /// Asking how a bake is doing, or stopping it, goes on while the person has control.
    func testSmokeToolsLookOrChangeByTheirAction() {
        for (tool, action, looks) in [("volume_bake", "status", true), ("volume_bake", "cancel", true), ("volume_bake", "run", false), ("volume_bake", "clear", false),
                                      ("scene_volume", "inspect", true), ("scene_volume", "add", false), ("scene_volume", "update", false),
                                      ("physics_simulate", "status", true), ("physics_simulate", "run", false), ("object_transform", "status", false)] {
            XCTAssertEqual(MCPToolGuide.onlyLooks(tool, ["action": .string(action)]), looks, "\(tool) \(action)")
        }
        XCTAssertFalse(MCPToolGuide.onlyLooks("volume_bake"))
        XCTAssertEqual(MCPToolGuide.doing("volume_bake", ["action": .string("run"), "object": .string("Plume")]), "Baking Plume")
        XCTAssertEqual(MCPToolGuide.doing("scene_volume", ["action": .string("add"), "kind": .string("fire")]), "Adding fire")
        XCTAssertTrue(MCPToolGuide.search("campfire").contains { $0.name == "scene_volume" })
    }

    func testACallNeverGoesOnInAnotherProject() throws {
        let theirs = TransactionHistory(initialSnapshot: .makeDefault()), ours = history
        XCTAssertNotEqual(theirs.committedSnapshot.documentID, scene.documentID)
        for moved in [false, true] {
            history = ours
            session.begin("Building", in: scene.documentID)
            session.didRead(scene)
            try agentEdit(try move("Cube", to: moved ? 2 : 3))
            // The person closes the project, and another one is in front now.
            session.forgetProject()
            history = theirs
            if moved { session.didRead(scene) }
            assertRefused("PROJECT_CHANGED") { try agentEdit(try move("Cube", to: 5)) }
            XCTAssertThrowsError(try session.stays(in: scene.documentID))
            XCTAssertEqual(session.end(failed: true), [])
        }
        // The next call was made for the project in front.
        session.begin("Building", in: scene.documentID)
        session.didRead(scene)
        try agentEdit(try move("Cube", to: 5))
        XCTAssertEqual(session.end(failed: false), [])
        // A call that opens a project goes on in that one.
        session.begin("Opening")
        session.forgetProject()
        session.moves(to: scene.documentID)
        try agentEdit(try move("Cube", to: 6))
        XCTAssertEqual(session.end(failed: false), [])
    }

    func testNewsTellsMovingFromResizing() throws {
        var place = try object("Cube").transform
        place.scale *= 2
        person(.setTransform(objectID: try object("Cube").id, transform: place))
        _ = try call()
        for (change, words) in [({ (t: inout Transform) in t.scale *= 2 }, "Resized Cube"), ({ $0.translation.x += 1; $0.scale *= 2 }, "Moved and resized Cube"),
                                ({ $0.rotation = Quatd(x: 0, y: 1, z: 0, w: 0) }, "Turned Cube")] as [((inout Transform) -> Void, String)] {
            change(&place)
            person(.setTransform(objectID: try object("Cube").id, transform: place))
            XCTAssertEqual(try call(), [words])
        }
    }

    func testUndoByThePersonIsNews() throws {
        _ = try call(try move("Cube", to: 2))
        guard case .success = history.undo() else { return XCTFail("Nothing to undo.") }
        session.begin("Looking")
        session.didRead(scene)
        XCTAssertEqual(session.end(failed: false), ["Moved Cube"])
    }

    func testOneCallIsOneUndoStep() throws {
        let start = scene
        person(try move("Camera", to: 9))
        let before = scene
        _ = try call(try move("Cube", to: 2), .updateEnvironment({ var sky = before.environment; sky.exposureStops = 1; return sky }()),
                     try move("Key Light", to: 5))
        let after = scene
        XCTAssertEqual(history.undoCount, 2)
        XCTAssertEqual(history.undoLabel, "Claude: Edit")
        XCTAssertEqual(history.undoAuthor, "Claude")
        guard case .success = history.undo() else { return XCTFail("The step cannot be undone.") }
        XCTAssertEqual(scene.semanticHash(), before.semanticHash())
        XCTAssertNil(history.undoAuthor, "The step below is the person's.")
        XCTAssertEqual(history.redoAuthor, "Claude")
        guard case .success = history.redo() else { return XCTFail("The step cannot be redone.") }
        XCTAssertEqual(scene.semanticHash(), after.semanticHash())
        _ = history.undo()
        _ = history.undo()
        XCTAssertEqual(scene.semanticHash(), start.semanticHash())
    }

    func testStepsSayWhatReallyHappened() throws {
        _ = try call(try move("Cube", to: 2))
        XCTAssertEqual(session.steps.map(\.text), ["Moved Cube"])
        XCTAssertEqual(try call(), [])
        XCTAssertEqual(session.steps.count, 1, "Looking is not a step.")
        session.say("Now the roof")
        XCTAssertEqual(session.steps.last?.isRemark, true)
        XCTAssertNil(session.current)
    }

    func testAnotherProjectHasNoNews() throws {
        _ = try call(try move("Cube", to: 2))
        session.forgetProject()
        history = TransactionHistory(initialSnapshot: .makeEmpty())
        XCTAssertEqual(try call(), [])
        XCTAssertEqual(session.steps, [], "Steps in the last project are not steps in this one.")
        session.say("First the walls")
        session.forgetProject()
        XCTAssertEqual(session.steps.map(\.text), ["First the walls"], "What it said before it built anything stays.")
    }
}
