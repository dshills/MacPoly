import Foundation
import PolyCore

/// Who may change a project while an agent is connected to it.
public enum AgentControl: String, Sendable, Equatable {
    /// The agent builds and the person looks on.
    case watching
    /// Both build.
    case together
    /// Nobody builds until the person decides.
    case paused
    /// The person builds and the agent waits.
    case yours

    public var agentMayBuild: Bool { self == .watching || self == .together }
    public var personMayBuild: Bool { self == .together || self == .yours }
}

/// One thing the agent did, for the list beside the canvas.
public struct AgentStep: Sendable, Identifiable, Equatable {
    public enum State: Sendable, Equatable { case running, done, failed, stopped }
    public let id: Int
    public var text: String
    public var state: State
    /// The agent's own words, not something MacPoly saw happen.
    public var isRemark = false
    /// The text with what became of it, where a mark alone could be missed.
    public var line: String { state == .stopped ? "Stopped: \(text)" : text }
}

/// One agent at work in one project: who has control, what the agent did, and what it already knows.
///
/// Work planned on an old project is refused, never merged. Scripts follow the same rule.
public struct AgentSession: Sendable {
    public private(set) var name: String
    public private(set) var control: AgentControl
    public private(set) var steps: [AgentStep] = []
    /// What the agent is doing right now.
    public private(set) var current: AgentStep?
    /// The state that Resume and Hand Back return to.
    private var resumesTo: AgentControl
    public var returnsTo: AgentControl { resumesTo }

    /// The project as the agent last saw it.
    private var seen: DocumentSnapshot?
    /// The project as this call last read or left it.
    private var planned: DocumentSnapshot?
    private var atStart: DocumentSnapshot?
    /// The project this call began in. Its edits may land nowhere else.
    private var home: DocumentID?
    /// What the person did that the agent has not been told.
    private var news: [SceneChanges] = []
    /// What the person did before work that ended between two calls. The next call tells it.
    private var owed: [SceneChanges] = []
    private var stepsMade = 0
    /// Whether the agent changed this project yet.
    public private(set) var hasBuilt = false
    private var nextID = 0
    private static let remembered = 200

    public init(name: String, control: AgentControl) {
        self.name = name
        self.control = control
        resumesTo = control.agentMayBuild ? control : .together
    }

    // MARK: Control

    public mutating func pause() {
        guard control.agentMayBuild else { return }
        resumesTo = control
        control = .paused
    }

    public mutating func takeOver() {
        if control.agentMayBuild { resumesTo = control }
        control = .yours
    }

    /// Resume after a pause, or Hand Back after taking over.
    public mutating func handBack() {
        guard !control.agentMayBuild else { return }
        control = resumesTo
    }

    public mutating func buildTogether() {
        control = .together
        resumesTo = .together
    }

    public mutating func rename(_ name: String) { self.name = name }

    // MARK: One tool call

    public mutating func begin(_ text: String, in project: DocumentID? = nil) {
        home = project
        nextID += 1
        current = AgentStep(id: nextID, text: text, state: .running)
        (planned, atStart, news, stepsMade) = (nil, nil, owed, 0)
        owed = []
    }

    /// The call itself opened or started this project, so it goes on there.
    public mutating func moves(to project: DocumentID) { home = project }

    /// Refuses another project than the one the call began in, such as when the person closed that one meanwhile.
    public func stays(in project: DocumentID) throws {
        guard let home, home != project else { return }
        throw MCPToolError(code: "PROJECT_CHANGED", message: "This is not the project the call began in. Nothing was changed here.",
                           suggestedAction: "Call session_status to see which project you are in now, and ask the person before you go on there.")
    }

    public mutating func didRead(_ scene: DocumentSnapshot) {
        guard home == nil || home == scene.documentID else { return }
        if atStart == nil { atStart = scene }
        if let known = planned ?? seen, known.documentID == scene.documentID, known.revision != scene.revision {
            let changes = SceneChanges(from: known, to: scene)
            if !changes.isEmpty { news.append(changes) }
        }
        planned = scene
    }

    /// Whether an edit may go through. `result` is what the project would become, worked out only when it matters.
    public mutating func check(_ current: DocumentSnapshot, becoming result: () throws -> DocumentSnapshot) throws {
        guard control.agentMayBuild else { throw Self.personInControl }
        try stays(in: current.documentID)
        if let planned, planned.documentID == current.documentID, planned.revision != current.revision {
            didRead(current)
            throw MCPToolError(code: "PROJECT_CHANGED", message: "The person changed the project during this call. Nothing was changed.",
                               suggestedAction: "Look at what changed, then call the tool again if it still makes sense.")
        }
        let theirs = news.reduce(into: Set<String>()) { $0.formUnion($1.touched) }
        guard !theirs.isEmpty, stepsMade == 0 else { return }
        guard theirs.isDisjoint(with: SceneChanges(from: current, to: try result()).touched) else {
            throw MCPToolError(code: "PERSON_CHANGED_THIS",
                               message: "The person changed the same thing since you last looked. Nothing was changed.",
                               suggestedAction: "Keep the person's change if you can. Calling the tool again goes ahead.")
        }
    }

    /// True when the next edit belongs to the same undo step as the one before it.
    public var joinsLastStep: Bool { stepsMade > 0 }

    public mutating func didApply(_ scene: DocumentSnapshot) {
        if home == nil { home = scene.documentID }
        planned = scene
        stepsMade += 1
        hasBuilt = true
    }

    /// A script the agent sent has finished. Returns what the person changed since the agent last looked.
    public mutating func didRunScript(from before: DocumentSnapshot, to after: DocumentSnapshot, text: String) -> [String] {
        var theirs = [String]()
        if let seen, seen.documentID == before.documentID, seen.revision != before.revision { theirs = SceneChanges(from: seen, to: before).lines }
        // A call that only looks may be going on. Its own view of the project moves along, so the script is not taken for the person's work.
        if planned != nil { planned = after }
        seen = after
        if after.revision != before.revision { hasBuilt = true }
        nextID += 1
        remember(AgentStep(id: nextID, text: text, state: .done))
        return theirs
    }

    public mutating func didFailScript(_ text: String) {
        nextID += 1
        remember(AgentStep(id: nextID, text: text, state: .failed))
    }

    /// Work that ended on its own, such as a long bake, perhaps after its call. It is a step of the agent, not news from the person.
    public mutating func didFinish(_ text: String, from before: DocumentSnapshot, to after: DocumentSnapshot) {
        if let known = planned {
            // A call that planned on an older project is still refused.
            if known.revision == before.revision { planned = after }
        } else if let known = seen, known.documentID == before.documentID {
            let theirs = SceneChanges(from: known, to: before)
            if known.revision != before.revision, !theirs.isEmpty { if current == nil { owed.append(theirs) } else { news.append(theirs) } }
            seen = after
        }
        hasBuilt = true
        nextID += 1
        remember(AgentStep(id: nextID, text: text, state: .done))
    }

    /// The agent undid or repeated its own step.
    public mutating func didStep(to scene: DocumentSnapshot) { planned = scene }

    /// The agent cancelled the call before it changed anything.
    public mutating func didStop() { current?.state = .stopped }

    /// Ends the call. Returns what the person did meanwhile, for the agent to read.
    public mutating func end(failed: Bool) -> [String] {
        if var step = current {
            if step.state != .stopped { step.state = failed ? .failed : .done }
            if stepsMade > 0, let atStart, let planned, let text = SceneChanges(from: atStart, to: planned).headline { step.text = text }
            if stepsMade > 0 || failed || step.state == .stopped { remember(step) }
        }
        current = nil
        if let planned { seen = planned }
        defer { (planned, atStart, news, stepsMade, home) = (nil, nil, [], 0, nil) }
        return news.flatMap(\.lines)
    }

    /// The agent's words, shown as such.
    public mutating func say(_ text: String) {
        nextID += 1
        remember(AgentStep(id: nextID, text: text, state: .done, isRemark: true))
    }

    /// The agent moves to another project, where it has seen nothing yet. A running call still belongs to its own.
    public mutating func forgetProject() {
        // The list tells what happened in the project that is on screen.
        if hasBuilt { steps = [] }
        (seen, planned, atStart, news, owed, stepsMade, hasBuilt) = (nil, nil, nil, [], [], 0, false)
    }

    public mutating func start(_ control: AgentControl) {
        self.control = control
        resumesTo = control.agentMayBuild ? control : .together
    }

    private mutating func remember(_ step: AgentStep) {
        steps.append(step)
        if steps.count > Self.remembered { steps.removeFirst(steps.count - Self.remembered) }
    }

    public static let personInControl = MCPToolError(
        code: "PERSON_IN_CONTROL",
        message: "The person has paused you or is editing by hand. Nothing was changed, and this is not a failure.",
        suggestedAction: "Call session_wait. It answers when the person hands back control and says what they changed. Looking at the scene still works."
    )
}
