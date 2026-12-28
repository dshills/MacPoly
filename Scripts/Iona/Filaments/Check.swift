import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

// Exercise the existing grooming command, then evaluate both of the hair
// deformation targets at full strength. Root motion is measured in local space.
guard (2...3).contains(CommandLine.arguments.count) else {
    throw PolyCoreError.invalidOperation("Pass a strand project and an optional new save path.")
}
let path = URL(fileURLWithPath: CommandLine.arguments[1])
let scene = try PackageReader().read(at: path).snapshot
guard let host = scene.objects.values.first(where: { $0.name == "01   Strand hair" }),
    let data = host.kind.meshData, let mesh = scene.meshes[data.meshID],
    let g = scene.grooms[host.id], let clipID = scene.renderSettings.activeClipID,
    let take = scene.clips[clipID]
else { throw PolyCoreError.invalidOperation("Expected a strand study with an active take.") }
let id = host.id
let h = TransactionHistory(initialSnapshot: scene)
let tuned = try g.configured(
    children: 2, clump: 0.50, materialSlot: g.materialSlot,
    shape: .init(curl: 0.05, frizz: 0.10))
precondition(h.commit(command: .setGroom(objectID: id, groom: tuned)).isCommitted)
precondition(h.currentSnapshot.grooms[id] == tuned)
_ = h.undo()
precondition(h.currentSnapshot.grooms[id] == g)
_ = h.redo()
precondition(h.currentSnapshot.grooms[id] == tuned)
let edited = try tuned.deformed(on: mesh)
let original = try g.deformed(on: mesh)
precondition(original.count == g.guides.count * 2 && edited.count == g.guides.count * 3)
print(
    "PASS", path.lastPathComponent, "children, clump, curl and frizz, undo/redo", original.count, "to",
    edited.count)
print("Active clip", take.name)
for name in ["Breeze", "Settle"] {
    guard let key = data.shapeKeys.first(where: { $0.name == name }) else {
        throw PolyCoreError.invalidOperation("Missing motion target.")
    }
    let points = mesh.vertices.map {
        SIMD3<Double>($0.position.x, $0.position.y, $0.position.z) + (key.vertexDeltas[$0.id] ?? .zero)
    }
    guard let moved = mesh.deformed(to: points) else { fatalError("Unusable key") }
    let next = try g.deformed(on: moved)
    precondition(next.count == original.count)
    var root = 0.0
    var tip = 0.0
    var count = 0
    for (a, b) in zip(original, next) where a.childIndex == 0 {
        root = max(root, simd_distance(a.points.first!, b.points.first!))
        tip = max(tip, simd_distance(a.points.last!, b.points.last!))
        count += 1
    }
    print(name, count, "guides, root drift (mm)", root * 1000, "max tip movement (mm)", tip * 1000)
    precondition(count == g.guides.count && root < 1e-7 && tip > 0.00005)
}
if CommandLine.arguments.count > 2 {
    let output = URL(fileURLWithPath: CommandLine.arguments[2])
    guard !FileManager.default.fileExists(atPath: output.path) else {
        throw PolyCoreError.invalidOperation("Choose an unused path for the edited copy.")
    }
    _ = try PackageWriter().write(snapshot: h.currentSnapshot, to: output)
    let copy = try PackageReader().read(at: output).snapshot
    precondition(copy.grooms[id] == tuned && copy.semanticHash() == h.currentSnapshot.semanticHash())
    print("PASS edited copy reopened")
}
