// Invoked by workflow_autumn.py. Timings include the edit transaction and full evaluation.
import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

private enum Failure: Error {
    case fixture, edit, refusal, history, scene, placement, reopen
}

private struct Stage: Encodable {
    let name: String
    let seconds: Double
}

private struct Observation: Encodable {
    let frame: Int
    let ids: [String]
}

private struct Report: Encodable {
    var stages: [Stage] = []
    var roots: [String: [Double]] = [:]
    var observations: [Observation] = []
}

@main private enum Autumn {
    static func main() throws {
        let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let target = out.appendingPathComponent("Growth.macpoly")
        let source = URL(fileURLWithPath: "docs/milestones/P06-AutumnIsland.macpoly")
        var report = Report()
        func timed<T>(_ name: String, _ body: () throws -> T) rethrows -> T {
            let start = DispatchTime.now().uptimeNanoseconds
            let value = try body()
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            report.stages.append(Stage(name: name, seconds: Double(elapsed) / 1e9))
            return value
        }
        let base = try timed("Open original") { try PackageReader().read(at: source).snapshot }
        guard !base.isReadOnly, !FileManager.default.fileExists(atPath: target.path),
              let host = base.objects.values.first(where: { $0.name == "Autumn Island" }),
              var graph = host.kind.meshData?.geometryGraph,
              let crown = graph.nodes.firstIndex(where: { $0.name == "Crown" }),
              let scatter = graph.nodes.firstIndex(where: { $0.name == "Scatter" }) else {
            throw Failure.fixture
        }
        let history = TransactionHistory(initialSnapshot: base)
        let live = SceneEvaluator()
        func solve() -> RenderPacket {
            live.evaluate(snapshot: history.committedSnapshot, frame: 0, quality: .full)
        }
        func inspect(_ packet: RenderPacket, _ radius: Double, _ frame: Int = 0) throws -> [RenderPlacement] {
            guard !packet.hasBlockingErrors, packet.instanceBatches.count == 1,
                  packet.evaluatedTick == TimeClock.frameToTicks(frame: frame, fps: 24),
                  let batch = packet.instanceBatches.first, batch.prototype.objectID == host.id,
                  let mesh = packet.meshes[batch.prototype.contentKey]?.meshHandle, mesh.faceCount == 26,
                  let r = mesh.vertices.map({ hypot($0.position.x, $0.position.z) }).max(),
                  abs(r - radius) < 1e-5 else { throw Failure.scene }
            return batch.placements
        }
        let original = timed("Evaluate original") { solve() }
        let all = try inspect(original, 0.43)
        guard all.count == 860, Set(all.map(\.stableID)).count == 860 else { throw Failure.fixture }
        let prototype = original.instanceBatches[0].prototype
        for tree in all {
            let m = prototype.worldMatrix * tree.localMatrix.placementMatrix
            report.roots[String(tree.stableID)] = [m.columns.3.x, m.columns.3.y, m.columns.3.z]
        }
        let changed = try timed("Thin woodland and widen crowns") {
            try graph.nodes[scatter].fields?.editSocket(id: "density", value: .float(0.73))
            graph.nodes[crown].parameters["radius"] = .float(0.62)
            guard history.commit(command: .setGeometryGraph(objectID: host.id, graph: graph)).isCommitted else {
                throw Failure.edit
            }
            return solve()
        }
        let thin = try inspect(changed, 0.62)
        let editedHash = history.committedSnapshot.semanticHash()
        guard thin == Array(all.prefix(645)), editedHash != base.semanticHash() else { throw Failure.edit }

        var bad = graph
        bad.nodes[scatter].fields?.version = 99
        let refused = timed("Refuse unknown field version") {
            history.commit(command: .setGeometryGraph(objectID: host.id, graph: bad))
        }
        guard !refused.isCommitted, history.committedSnapshot.semanticHash() == editedHash else {
            throw Failure.refusal
        }
        let undo = try timed("Undo and evaluate") {
            _ = try history.undo().get()
            return solve()
        }
        guard try inspect(undo, 0.43) == all, history.committedSnapshot.semanticHash() == base.semanticHash() else {
            throw Failure.history
        }
        let redo = try timed("Redo and evaluate") {
            _ = try history.redo().get()
            return solve()
        }
        guard try inspect(redo, 0.62) == thin, history.committedSnapshot.semanticHash() == editedHash else {
            throw Failure.history
        }
        try timed("Save") { _ = try PackageWriter().write(snapshot: history.committedSnapshot, to: target) }
        let reopened = try timed("Reopen") { try PackageReader().read(at: target).snapshot }
        guard !reopened.isReadOnly, reopened.semanticHash() == editedHash else { throw Failure.reopen }
        let fresh = SceneEvaluator()
        for frame in Array(0...10) + (0..<10).reversed() {
            let packet = timed("Seek \(frame)") {
                fresh.evaluate(snapshot: reopened, frame: frame, quality: .full)
            }
            let trees = try inspect(packet, 0.62, frame)
            guard all.starts(with: trees), packet.instanceBatches[0].prototype.worldMatrix == prototype.worldMatrix else {
                throw Failure.placement
            }
            report.observations.append(Observation(frame: frame, ids: trees.map { String($0.stableID) }))
        }
        try JSONEncoder().encode(report).write(to: out.appendingPathComponent("native.json"), options: .withoutOverwriting)
    }
}
