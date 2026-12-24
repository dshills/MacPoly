import PolyCore
import PolyEvaluation
import PolyMCP

/// Bakes for an agent with the controller of the document's own window. So the person sees the progress and can stop it.
struct VolumeAgentBakes: VolumeBakeRunner {
    let agent: any VolumeBakeAgent
    /// The open document, or nil when it was closed.
    let find: @MainActor @Sendable (DocumentID) -> (volumes: VolumeController, host: any VolumeHost)?

    private static let closed = MCPToolError(code: "DOCUMENT_CHANGED", message: "That project is no longer open. Nothing was baked.")

    @MainActor
    func start(_ id: ObjectID, in snapshot: DocumentSnapshot, onlyIfUnchanged: Bool) async throws -> Task<Void, any Error> {
        guard let (volumes, host) = find(snapshot.documentID) else { throw Self.closed }
        if let other = volumes.running { throw MCPToolError.bakeRunning(other, startedBy: volumes.starter.isAgent(agent) ? nil : volumes.starter.agentName ?? "the person", in: host.volumeDocument) }
        guard !host.isVolumeBlocked else {
            throw MCPToolError(code: "PERSON_IS_EDITING", message: "The person is using a tool now, so nothing was baked.", suggestedAction: "Try again in a moment.")
        }
        guard !onlyIfUnchanged || host.volumeDocument.revision == snapshot.revision else { throw MCPToolError.bakeOutdated }
        let (ends, end) = AsyncStream<VolumeController.End>.makeStream()
        volumes.bake(id, in: host, by: .agent(agent), onlyIfUnchanged: onlyIfUnchanged) { end.yield($0); end.finish() }
        return Task {
            for await result in ends {
                switch result {
                case .stored: return
                case .cancelled: throw MCPToolError.bakeCancelled
                case .outdated: throw MCPToolError.bakeOutdated
                case .held: throw MCPToolError.bakeHeld
                case .failed(let reason): throw MCPToolError(code: "BAKE_FAILED", message: reason.message)
                }
            }
            throw MCPToolError.bakeCancelled
        }
    }

    @MainActor
    func activity(of id: ObjectID, in document: DocumentID) async -> VolumeBakeActivity {
        guard let (volumes, host) = find(document) else { return .init() }
        if volumes.running == id { return .init(progress: volumes.progress ?? 0, isByAgent: volumes.starter.agentName != nil, isHeld: volumes.isHeld) }
        guard case .failed(let reason)? = volumes.state(of: id, in: host.volumeDocument) else { return .init() }
        return .init(failure: reason.message)
    }

    @MainActor
    func cancel(_ id: ObjectID, in snapshot: DocumentSnapshot) async throws {
        guard let (volumes, _) = find(snapshot.documentID) else { throw Self.closed }
        guard volumes.running == id else { throw MCPToolError.bakeNotRunning(id, in: snapshot) }
        guard let name = volumes.starter.agentName else { throw MCPToolError.bakeOfPerson(id, in: snapshot) }
        guard volumes.starter.isAgent(agent) else { throw MCPToolError.bakeOfAnotherAgent(id, name, in: snapshot) }
        volumes.cancel()
    }
}
