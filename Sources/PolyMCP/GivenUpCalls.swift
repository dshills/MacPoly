import Foundation
import os
import PolyCore

/// One tool call from its start to its answer, and whether anybody still waits for it.
///
/// A call that is cancelled before its first edit changes nothing. After its first edit it is finished, so that no half of
/// a change stays behind, and its answer is kept for a repeat of the same call.
public final class ServedCall: Sendable {
    @TaskLocal public static var current: ServedCall?

    private struct State {
        var work: Task<MCPToolCallResult, Never>?
        var hasApplied = false, isStopped = false, isUnheard = false
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    init() {}

    var isStopped: Bool { state.withLock { $0.isStopped } }
    var hasApplied: Bool { state.withLock { $0.hasApplied } }
    /// Nobody waits for the answer any more.
    var isGivenUp: Bool { state.withLock { $0.isStopped || $0.isUnheard } }

    func run(_ body: @escaping @Sendable () async -> MCPToolCallResult) async -> MCPToolCallResult {
        let work = Task { await Self.$current.withValue(self, operation: body) }
        if state.withLock({ $0.work = work; return $0.isStopped }) { work.cancel() }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }

    /// Waits for the end of the work. Nil when it never began.
    func result() async -> MCPToolCallResult? { await state.withLock { $0.work }?.value }

    /// A host asks this right before each change. From the first one on, the call can no longer be stopped.
    public func mayApply() throws {
        guard state.withLock({ state in
            if !state.isStopped { state.hasApplied = true }
            return state.hasApplied
        }) else { throw Self.stopped }
    }

    /// For a change that something else made for this call, such as a bake. A cancel that came meanwhile was too late.
    func didApply() {
        state.withLock { state in
            state.hasApplied = true
            if state.isStopped { (state.isStopped, state.isUnheard) = (false, true) }
        }
    }

    /// The caller no longer waits. `stops` ends the work too, unless some of it is in the project already.
    func giveUp(stops: Bool) {
        state.withLock { state -> Task<MCPToolCallResult, Never>? in
            guard stops, !state.hasApplied else { state.isUnheard = true; return nil }
            state.isStopped = true
            return state.work
        }?.cancel()
    }

    static let stopped = MCPToolError(code: "CANCELLED", message: "The call was cancelled. Nothing was changed.")
}

/// The state of one project, to tell whether anything happened in it since.
public struct SceneMark: Sendable, Equatable {
    public let project: DocumentID, revision: UInt64
    public init(_ scene: DocumentSnapshot) { (project, revision) = (scene.documentID, scene.revision) }
}

/// The latest change of each agent, kept in case its answer never arrived.
///
/// An agent that starts again is known only by the name its program gives. So an answer is handed on only for the same tool
/// and settings in the same unchanged project, for a few minutes, and always with a note.
public final class KeptWork: Sendable {
    final class Work: Sendable {
        fileprivate let agent: String, request: String, project: DocumentID?, maker: ServedCall
        fileprivate struct State {
            /// The latest call that got this answer.
            var holder: ServedCall
            var end: (result: MCPToolCallResult, scene: SceneMark, at: ContinuousClock.Instant)?
        }
        fileprivate let state: OSAllocatedUnfairLock<State>

        fileprivate init(agent: String, request: String, project: DocumentID?, maker: ServedCall) {
            (self.agent, self.request, self.project, self.maker) = (agent, request, project, maker)
            state = OSAllocatedUnfairLock(initialState: State(holder: maker))
        }

        /// Called when the work changed the project.
        func ended(_ result: MCPToolCallResult, scene: SceneMark) {
            state.withLock { $0.end = (result, scene, .now) }
        }
    }

    private let works = OSAllocatedUnfairLock(initialState: [String: Work]())
    private let lifetime: Duration

    public init(lifetime: Duration = .seconds(300)) { self.lifetime = lifetime }

    static let note = "This call was already done: MacPoly finished it earlier, but the answer did not reach the program that sent it. This is that answer, and nothing was done twice. To do it once more, send the call again."

    /// The kept answer to the same request, when nobody heard it and nothing happened in the project since.
    /// While the first call still runs, this waits for its end.
    func answer(to request: String, from agent: String, for call: ServedCall, scene: @Sendable () async -> SceneMark?) async -> MCPToolCallResult? {
        let now = await scene()
        guard let work = works.withLock({ $0[agent] }), work.request == request, !work.maker.isStopped,
              work.state.withLock({ $0.holder.isGivenUp && ($0.end != nil || work.project == now?.project) }) else { return nil }
        _ = await work.maker.result()
        let after = await scene()
        return work.state.withLock { state in
            guard let end = state.end, end.scene == after, .now - end.at < lifetime else { return nil }
            state.holder = call
            return MCPToolCallResult(content: end.result.content + [.text(Self.note)], isError: end.result.isError)
        }
    }

    func begin(_ request: String, from agent: String, by call: ServedCall, in project: DocumentID?) -> Work {
        let work = Work(agent: agent, request: request, project: project, maker: call)
        works.withLock { $0[agent] = work }
        return work
    }
}

/// The calls of one connection, found again by the ID the caller gave them.
final class ServedCalls: Sendable {
    private struct State {
        var calls: [(id: JSONRPCID, call: ServedCall, isOver: Bool)] = []
        /// Cancelled before they were read.
        var early: [JSONRPCID] = []
    }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private static let remembered = 16

    /// Nil when the call was cancelled before it began.
    func begin(_ id: JSONRPCID) -> ServedCall? {
        state.withLock { state in
            if let index = state.early.firstIndex(of: id) {
                state.early.remove(at: index)
                return nil
            }
            // Calls that are over stay a while, because the news that nobody heard the answer comes later.
            while state.calls.count >= Self.remembered, let old = state.calls.firstIndex(where: \.isOver) { state.calls.remove(at: old) }
            let call = ServedCall()
            state.calls.append((id, call, false))
            return call
        }
    }

    func end(_ call: ServedCall) {
        state.withLock { state in
            if let index = state.calls.firstIndex(where: { $0.call === call }) { state.calls[index].isOver = true }
        }
    }

    func giveUp(_ id: JSONRPCID, stops: Bool) {
        let found = state.withLock { state -> (ServedCall, Bool)? in
            if let known = state.calls.last(where: { $0.id == id }) { return (known.call, known.isOver) }
            if stops { state.early = state.early.suffix(Self.remembered - 1) + [id] }
            return nil
        }
        if let (call, isOver) = found { call.giveUp(stops: stops && !isOver) }
    }

    /// The program that sent them has ended. What it asked for is finished all the same.
    func giveUpAll() {
        for entry in state.withLock({ $0.calls.filter { !$0.isOver } }) { entry.call.giveUp(stops: false) }
    }
}

/// What the helper knows about calls the agent gave up on. The agent's messages are read ahead, so a cancel arrives while a call still runs.
final class HelperCalls: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (sent: JSONValue?.none, givenUp: [JSONValue]()))
    private let forward: @Sendable (String) -> Void

    init(forward: @escaping @Sendable (String) -> Void) { self.forward = forward }

    /// True when the line was a cancel notice. The one for the call that is with the app goes there at once.
    func hears(_ line: String) -> Bool {
        guard let id = MacPolyMCPServer.cancelledID(in: line) else { return false }
        let isSent = state.withLock { state in
            state.givenUp = state.givenUp.suffix(31) + [id]
            return state.sent == id
        }
        if isSent { forward(line) }
        return true
    }

    /// False when the agent gave up before the call was sent. Then it is never sent.
    func willSend(_ id: JSONValue?) -> Bool {
        state.withLock { state in
            if let id, state.givenUp.contains(id) { return false }
            state.sent = id
            return true
        }
    }

    func isGivenUp(_ id: JSONValue?) -> Bool { state.withLock { state in id.map(state.givenUp.contains) ?? false } }
}
