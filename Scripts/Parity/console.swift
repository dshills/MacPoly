import Foundation
import PolyCore
import PolyAutomation

struct Reference: Codable {
    let version: String
    let objects: [String: [Double]]
    let active: String
    let selection: [String]
}
let fixture = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
let source = fixture.components(separatedBy: "# BEGIN CONSOLE\n")[1].components(separatedBy: "# END CONSOLE")[0]
let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
let initial = DocumentSnapshot.makeEmpty()
let history = TransactionHistory(initialSnapshot: initial)
let preview = try PythonConsole.prepare(source, snapshot: initial)
try preview.validate(source: source, snapshot: history.currentSnapshot, selection: history.effectiveSelection)
guard let command = preview.automation.command, history.undoCount == 0,
      history.commit(command: command).isCommitted, history.undoCount == 1 else {
    throw AutomationError("Expected exactly one console edit group.")
}
let scene = history.currentSnapshot
let selection = history.effectiveSelection
guard scene.objects.count == reference.objects.count,
      reference.selection == selection.selectedObjectIDs.compactMap({ scene.objects[$0]?.name }).sorted(),
      let active = selection.activeObjectID, scene.objects[active]?.name == reference.active,
      preview.output == "Panel 0 8\nTorus 1\n" else {
    throw AutomationError("Selection, object count or console output mismatch.")
}
var maximum = 0.0
for obj in scene.objects.values {
    guard let expected = reference.objects[obj.name], expected.count == 12,
          let id = obj.kind.meshData?.meshID, let mesh = scene.meshes[id] else {
        throw AutomationError("Missing object \(obj.name)")
    }
    let t = obj.transform.translation, s = obj.transform.scale
    let box = mesh.bounds.transformed(by: scene.worldMatrix(objectID: obj.id))
    let actual = [t.x, t.y, t.z, s.x, s.y, s.z, box.min.x, box.min.y, box.min.z, box.max.x, box.max.y, box.max.z]
    let error = zip(expected, actual).map { abs($0 - $1) }.max()!
    guard error <= 0.000001 else { throw AutomationError("\(obj.name) transforms or bounds differ by \(error)") }
    maximum = max(maximum, error)
}
_ = try history.undo().get()
guard history.currentSnapshot.semanticHash() == initial.semanticHash() else { throw AutomationError("Undo mismatch") }
_ = try history.redo().get()
guard history.currentSnapshot.semanticHash() == scene.semanticHash() else { throw AutomationError("Redo mismatch") }
print("Blender \(reference.version), \(scene.objects.count) objects, \(preview.edits.count) edits, one undo/redo, max error \(maximum)")
