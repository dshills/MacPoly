import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

// Relight a private Head II study. Reject other rigs rather than replacing
// an artist's lighting. All five sources stay individually editable.
func window(in scene: DocumentSnapshot) throws -> DocumentCommand {
    let expected = ["01  Softbox", "02  Bounce", "03  Rim", "04  Edge", "05  Catch"]
    let from = [4.10, 1.62, 1.44, 1.06, 5.80]
    let to = [3.12, 3.90, 2.00, 1.00, 1.15]
    let centers: [SIMD3<Double>] = [[-0.68, 0.35, 0.25], [0.18, 0.10, 0.70]]
    let panels: [LightKind] = [.area(width: 0.35, height: 0.81), .area(width: 0.55, height: 0.52)]
    let bad = PolyCoreError.invalidOperation("Expected the original five Head II Studio lamps.")
    let lamps = scene.objectOrder.compactMap { scene.objects[$0] }.filter {
        $0.kind.lightData != nil && scene.effectiveRenderVisible(objectID: $0.id)
    }
    guard lamps.count == expected.count else { throw bad }
    var edits = [DocumentCommand]()
    for (i, name) in expected.enumerated() {
        guard let obj = lamps.first(where: { $0.name == name }), var light = obj.kind.lightData,
              case .area = light.kind, light.intensity == from[i], obj.parentID == nil,
              scene.collections[obj.collectionID]?.name == "Studio" else { throw bad }
        light.intensity = to[i]
        if i < centers.count {
            light.kind = panels[i]
            let pose = CameraMath.cameraWorldTransform(eye: centers[i], target: [0, 0, 0.051])
            edits.append(.setTransform(objectID: obj.id, transform: pose))
        }
        edits.append(.updateLight(objectID: obj.id, light: light))
    }
    return .batch(commands: edits, label: "Balance portrait lights")
}
let args = CommandLine.arguments
let src = URL(fileURLWithPath: args[1])
let dst = URL(fileURLWithPath: args[2])
try FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)
for name in args.dropFirst(3) {
    try autoreleasepool {
        let out = dst.appendingPathComponent(name + ".macpoly")
        let read = try PackageReader().read(at: src.appendingPathComponent(name + ".macpoly"))
        let scene = read.snapshot
        guard !FileManager.default.fileExists(atPath: out.path), !read.requiresRepair, !scene.isReadOnly else {
            throw PolyCoreError.invalidOperation("Use an intact original and a fresh destination.")
        }
        let history = TransactionHistory(initialSnapshot: scene)
        let change = history.commit(command: try window(in: scene))
        guard change.isCommitted else { print(change); exit(1) }
        let result = history.currentSnapshot
        let hash = result.semanticHash()
        precondition((try? window(in: result)) == nil)
        _ = try history.undo().get()
        precondition(history.currentSnapshot.semanticHash() == scene.semanticHash())
        _ = try history.redo().get()
        precondition(history.currentSnapshot.semanticHash() == hash)
        _ = try PackageWriter().write(snapshot: result, to: out)
        let copy = try PackageReader().read(at: out)
        precondition(!copy.requiresRepair && !copy.snapshot.isReadOnly && copy.snapshot.semanticHash() == hash)
        print(name, "undo, redo, repeated-edit refusal and reopen passed", hash)
    }
}
