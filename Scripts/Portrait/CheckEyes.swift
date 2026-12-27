// Run against Debug products with testing enabled. The registry is internal.
import Foundation
import PolyCore
import PolyStorage
import simd

@testable import PolyMCP

guard (2...3).contains(CommandLine.arguments.count) else {
    throw PolyCoreError.invalidOperation("Expected eye study directory and optional Mira directory")
}
let root = URL(fileURLWithPath: CommandLine.arguments[1])
func read(_ name: String, in dir: URL = root) throws -> DocumentSnapshot {
    try PackageReader().read(at: dir.appending(path: name + ".macpoly")).snapshot
}
let original = try read("Optical")
let female = CommandLine.arguments.count == 3
let variant = female ? URL(fileURLWithPath: CommandLine.arguments[2]) : root
let scene = try female ? read("Mira", in: variant) : original
let script = try read("Scripted", in: variant)
if female {
    precondition(scene.documentID != original.documentID)
    precondition(scene.objects == original.objects && scene.renderSettings == original.renderSettings)
    let changed = scene.meshes.filter { original.meshes[$0.key]?.contentHashHex != $0.value.contentHashHex }
    precondition(changed.count == 1 && changed.values.first?.vertexCount == 7822)
    let head = changed.values.first!
    let before = original.meshes[head.meshID]!.vertices
    let after = head.vertices
    precondition(before.map(\.id) == after.map(\.id))
    for (a, b) in zip(before.suffix(272), after.suffix(272)) {
        precondition(SIMD3<Double>(pgVec3d: a.position) == SIMD3<Double>(pgVec3d: b.position))
    }
}
let look = try read("Look")
let softbox = try read("Softbox")
let native = TransactionHistory(initialSnapshot: scene)
var commands = [[String: Any]]()
func object(_ name: String) -> SceneObject {
    let found = scene.objects.values.filter { $0.name == name }
    precondition(found.count == 1, name)
    return found.first!
}
let key = object("Key")
precondition(scene.objects.filter { $0.key != key.id } == softbox.objects.filter { $0.key != key.id })
precondition(key.transform != softbox.objects[key.id]?.transform)
let cap = scene.materials.values.first { $0.name == "Cornea" }!
precondition(cap.transmissionFactor == 1 && cap.ior == 1.376 && cap.ior > 1.361)
// Verify the actual stored mesh. On the optical axis rays enter the
// dome, encounter the pupil and iris, then reach the hidden back pole.
@MainActor func checkCap(_ side: String) {
    let shell = object(side + " cornea")
    guard case .mesh(let data) = shell.kind, let mesh = scene.meshes[data.meshID] else {
        preconditionFailure("Missing cornea")
    }
    precondition(data.materialSlots.first == cap.id)
    let points = Dictionary(
        uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
    let poles = points.values.filter { hypot($0.x, $0.y) < 1e-9 }.map(\.z).sorted()
    let pupil = object(side + " pupil").transform.translation.z
    let iris = object(side + " iris").transform.translation.z
    precondition(poles.count == 2 && poles[1] > pupil && pupil > iris && iris > poles[0])
    let corners = mesh.corners
    var edges = Set<SIMD2<Int>>()
    let ids = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
    for face in mesh.faces {
        let start = Int(face.cornerStart)
        let row = corners[start..<(start + Int(face.cornerCount))].map(\.vertexID)
        let xyz = row.map { points[$0]! }
        let normal = simd_cross(xyz[1] - xyz[0], xyz[2] - xyz[0])
        precondition(simd_length(normal) > 1e-12)
        for i in row.indices {
            let a = ids[row[i]]!
            let b = ids[row[(i + 1) % row.count]]!
            precondition(edges.insert([a, b]).inserted)
            if xyz[i].z == poles[1] { precondition(normal.z > 0) }
            if xyz[i].z == poles[0] { precondition(normal.z < 0) }
        }
    }
    precondition(edges.allSatisfy { edges.contains([$0.y, $0.x]) })
}
let target = SIMD3<Double>(0.325, -0.006, 1.2)
for side in ["Left", "Right"] {
    checkCap(side)
    let gaze = object(side + " gaze")
    for part in ["cornea", "iris", "sclera", "pupil"] {
        precondition(object(side + " " + part).parentID == gaze.id)
    }
    let margin = object(side + " wet margin")
    precondition(margin.parentID == nil && script.objects[margin.id] == margin && look.objects[margin.id] == margin)
    let aim = simd_normalize(target - gaze.transform.translation)
    let angles = SIMD3<Double>(-asin(aim.y), atan2(aim.x, aim.z), 0) * (180 / Double.pi)
    var pose = gaze.transform
    pose.rotation = .fromEulerXYZDegrees(angles)
    precondition(native.commit(command: .setTransform(objectID: gaze.id, transform: pose)).isCommitted)
    commands.append(["op": "object.transform", "id": gaze.id.uuidString, "degrees": [angles.x, angles.y, 0.0]])
    for frame in [look, script] {
        let applied = frame.objects[gaze.id]!.transform
        precondition(simd_distance(applied.rotation.rotate([0, 0, 1]), aim) < 1e-10)
        precondition(applied.translation == pose.translation && applied.scale == pose.scale)
    }
    let pupil = object(side + " pupil")
    var size = pupil.transform
    let factor = 2.75 / 2.18
    size.scale = [factor, factor, 1]
    precondition(native.commit(command: .setTransform(objectID: pupil.id, transform: size)).isCommitted)
    precondition(script.objects[pupil.id]?.transform == size)
    commands.append(["op": "object.transform", "id": pupil.id.uuidString, "scale": [factor, factor, 1.0]])
}
var iris = scene.materials.values.first { $0.name == "Iris" }!
iris.baseColorFactor = [0.35, 0.17, 0.08, 1]
precondition(native.commit(command: .updateMaterial(material: iris)).isCommitted)
precondition(script.materials == native.currentSnapshot.materials)
commands.append([
    "op": "material.set", "materialID": iris.id.uuidString, "settings": ["baseColor": [0.35, 0.17, 0.08, 1.0]],
])
let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
let tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
let request = try JSONSerialization.data(withJSONObject: ["version": 1, "commands": commands])
let result = await tools.callTool(
    name: "automation_run", arguments: ["request": .string(String(decoding: request, as: UTF8.self))])
precondition(!result.isError, String(describing: result))
let edited = await host.readSnapshot()
precondition(edited.semanticHash() == native.currentSnapshot.semanticHash())
let undone = try await host.undo()
precondition(undone.snapshot.semanticHash() == scene.semanticHash())
let redone = try await host.redo()
precondition(redone.snapshot.semanticHash() == edited.semanticHash())
print("Passed native, Python and MCP eye edits, undo and redo.")
