// Read-only geometry checks on the approved high-detail Iona package.
import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

@main struct DepthCheck {
    static func main() throws {
        let input = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let source = try PackageReader().read(at: input).snapshot
        let person = source.objects.values.first { $0.name == "Iona" }!.id
        let hair = source.objects.values.first { $0.name.hasSuffix("• Flax") }!.id
        func measure(_ scene: DocumentSnapshot) -> StudioCranialDepth {
            StudioCranialDepth(in: scene, person: person)!
        }
        let initial = measure(source).millimeters
        print("Initial", initial)
        fflush(nil)
        precondition(abs(initial - 189.3791411514164) < 0.000001)
        var locked = source
        locked.objects[hair]?.locked = true
        for (scene, target) in [(locked, 204.0), (source, 183.9), (source, 210.1), (source, Double.nan)] {
            do {
                _ = try measure(scene).edit(in: scene, to: target)
                preconditionFailure("Invalid edit accepted")
            } catch is PolyCoreError {}
        }
        var scene = source
        scene.objects[hair]?.name = "Artist hair"
        for target in [210, 184, 202.5, initial] {
            let change = try measure(scene).edit(in: scene, to: target)
            if target == 210 {
                let history = TransactionHistory(initialSnapshot: scene)
                guard case .committed = history.commit(command: change) else {
                    let outcome = try DocumentReducer.apply(command: change, to: scene, selection: .init()).get()
                    print("Not committed", outcome.estimatedDeltaBytes, outcome.changes.meshes)
                    fflush(nil)
                    throw PolyCoreError.invalidOperation("Expected one undoable depth edit.")
                }
                print("Retained history bytes", history.totalHistoryBytes)
                let hash = history.currentSnapshot.semanticHash()
                _ = try history.undo().get()
                precondition(scene.semanticHash() == history.currentSnapshot.semanticHash())
                _ = try history.redo().get()
                precondition(hash == history.currentSnapshot.semanticHash())
                scene = history.currentSnapshot
            } else {
                scene = try DocumentReducer.apply(command: change, to: scene, selection: .init()).get().snapshot
            }
            let value = measure(scene).millimeters
            precondition(abs(value - target) < 1e-8)
            for id in [person, hair] {
                let data = source.objects[id]!.kind.meshData!
                let a = source.meshes[data.meshID]!, b = scene.meshes[data.meshID]!
                precondition(scene.objects[id]!.kind.meshData!.shapeKeys == data.shapeKeys)
                precondition(scene.objects[id]!.kind.meshData!.skinBinding == data.skinBinding)
                precondition(a.vertexCount == b.vertexCount && a.faceCount == b.faceCount)
                var peak = 0.0
                for (v, w) in zip(a.vertices, b.vertices) {
                    let p = SIMD3<Double>(pgVec3d: v.position), q = SIMD3<Double>(pgVec3d: w.position)
                    precondition(v.id == w.id && p.x == q.x && p.y == q.y)
                    let y = (p.y - 1.4792) * 1000
                    if p.z >= 0.017 || (p.z >= -0.029 && y < 169) || y < (id == person ? 33 : -133) {
                        precondition(p == q)
                    }
                    peak = max(peak, abs(p.z - q.z) * 1000)
                }
                print(value, id == hair ? "hair" : "body", "peak displacement mm", peak)
                fflush(nil)
                precondition(target == initial ? peak < 1e-8 : peak > 4)
            }
        }
    }
}
