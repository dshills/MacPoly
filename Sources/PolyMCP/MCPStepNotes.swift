import Foundation
import os
import PolyCore
import simd

/// One notebook per agent. Checks run after a successful command and never
/// change the document or turn an accepted command into an error.
final class MCPStepNotes: Sendable {
    private let memory = OSAllocatedUnfairLock(initialState: (project: DocumentID?.none, book: StepNoteBook()))

    static func checks(_ tool: String, settings: [String: JSONValue]) -> Bool {
        guard !MCPToolGuide.onlyLooks(tool, settings) else { return false }
        return tool == "build_steps" || tool == "automation_run" || tool.hasPrefix("mesh_") ||
            tool.hasPrefix("object_add_") || tool.hasPrefix("modifier_") ||
            ["object_transform", "object_duplicate", "object_reparent", "object_apply_transform"].contains(tool)
    }

    func annotate(_ result: MCPToolCallResult, from old: DocumentSnapshot, to scene: DocumentSnapshot,
                  cut: (target: ObjectID, cutter: ObjectID)? = nil) -> MCPToolCallResult {
        guard old.documentID == scene.documentID, old.revision != scene.revision,
              scene.objects.count <= 2_048, !Task.isCancelled else { return result }
        let deadline = ContinuousClock.now + .milliseconds(25)
        var pieces = [StepPiece](), changed = Set<ObjectID>(), original = [ObjectID: MeshHandle]()
        var approximate = [BoundingBox3d]()
        // Check static meshes in world coordinates. Deformed meshes and live
        // stacks may be supporting another object, but their cages cannot
        // establish a gap, so suppress uncertain placement advice near them.
        for id in scene.objectOrder {
            guard ContinuousClock.now < deadline else { return result }
            guard let object = scene.objects[id], let data = object.kind.meshData,
                  let mesh = scene.meshes[data.meshID], mesh.faceCount > 0,
                  scene.effectiveViewportVisible(objectID: id) else { continue }
            let world = scene.worldMatrix(objectID: id)
            let previous = old.objects[id]
            let was = previous?.kind.meshData.flatMap { old.meshes[$0.meshID] }
            let edits = data.modifiers.filter(\.enabled)
            var cutters = [StepPiece.Cutter]()
            let altered = was !== mesh || object.transform != previous?.transform || object.parentID != previous?.parentID ||
                (object.parentID != nil && world != old.worldMatrix(objectID: id))
            guard data.geometryGraph == nil, data.skinBinding == nil, data.shapeKeys.isEmpty,
                  object.constraints.isEmpty, scene.sculpts[data.meshID] == nil,
                  scene.meshCaches[id] == nil, scene.meshMotions[id] == nil else {
                approximate.append(mesh.bounds.transformed(by: world))
                continue
            }

            if !edits.isEmpty {
                // A disjoint subtractor cannot change the mesh. All other live
                // modifiers need evaluated geometry, so leave those cases out.
                guard edits.count == 1, case let .boolean(.difference, target?) = edits[0].kind,
                      let cutter = Self.cutter(target, scene), edits != previous?.kind.meshData?.modifiers.filter(\.enabled) ||
                        altered || scene.worldMatrix(objectID: target) != old.worldMatrix(objectID: target),
                      Self.separate(mesh.bounds.transformed(by: world), cutter.mesh.bounds.transformed(by: cutter.world)) else {
                    approximate.append(mesh.bounds.transformed(by: world))
                    continue
                }
                cutters.append(cutter)
            } else if let cut, cut.target == id, let operand = Self.cutter(cut.cutter, old) {
                // A destructive Boolean may have removed its cutter.
                cutters.append(operand)
            }
            if altered || !cutters.isEmpty {
                changed.insert(id)
                original[id] = was
            }
            let free = object.physics.map { $0.kind != .obstacle } ?? false
            pieces.append(StepPiece(id: id, name: String(object.name.prefix(80)), mesh: mesh,
                                    world: world, isFree: free, cutters: cutters))
        }
        guard !changed.isEmpty, ContinuousClock.now < deadline else { return result }
        let check = StepCheck(pieces, changed: changed, before: original, within: ContinuousClock.now.duration(to: deadline))
        let notes = check.notes.filter { note in
            guard note.kind == .gap || note.kind == .floating else { return true }
            guard let part = pieces.first(where: { $0.id == note.objects.first }) else { return false }
            return !approximate.contains { !Self.separate(part.bounds, $0, padding: min(0.25, 0.08 * part.bounds.diagonal)) }
        }
        let news = memory.withLock { [changed] state in
            if state.project != scene.documentID { state = (scene.documentID, StepNoteBook()) }
            return state.book.news(notes, changed: changed)
        }
        guard !news.isEmpty, case let .text(text)? = result.content.first,
              case .object(var reply)? = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) else { return result }
        reply["stepNotes"] = .array(news.prefix(6).map { note in
            .object(["kind": .string(note.kind.rawValue), "summary": .string(note.plain),
                     "advice": .string(note.text), "objectIDs": .array(note.objects.map { .string($0.uuidString) })])
        })
        return .json(.object(reply), extraContent: Array(result.content.dropFirst()))
    }

    private static func cutter(_ id: ObjectID, _ scene: DocumentSnapshot) -> StepPiece.Cutter? {
        guard let object = scene.objects[id], let data = object.kind.meshData, data.geometryGraph == nil,
              !data.modifiers.contains(where: \.enabled), data.skinBinding == nil, data.shapeKeys.isEmpty,
              let mesh = scene.meshes[data.meshID] else { return nil }
        return .init(id: id, name: String(object.name.prefix(80)), mesh: mesh, world: scene.worldMatrix(objectID: id))
    }

    private static func separate(_ a: BoundingBox3d, _ b: BoundingBox3d, padding: Double = 0) -> Bool {
        let pad = SIMD3<Double>(repeating: padding)
        return any(a.max + pad .< b.min) || any(b.max + pad .< a.min)
    }
}
