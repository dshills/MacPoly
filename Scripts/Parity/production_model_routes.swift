import Foundation
@testable import MacPoly
import PolyCore
import PolyGeometry
import PolyStorage

/// Use the same editor action as Mesh > Grid Fill without presenting a dialog or a viewport.
@main @MainActor
struct DuctRoutes {
    static func require(_ ok: Bool, _ reason: String) throws {
        if !ok { throw PolyCoreError.invalidOperation(reason) }
    }

    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try require(ProcessInfo.processInfo.environment["MACPOLY_SIMULATE_NO_METAL"] == "1", "Run with production_model_routes.py")
        var scene = DocumentSnapshot.makeEmpty()
        var selection = SelectionState(mode: .edit, domain: .edge)
        var broken = selection
        for (n, side) in [(40, 1.0), (56, -1.0)] {
            var rim = [SIMD3<Double>]()
            var indices = [UInt32]()
            for i in 0..<n {
                let a = Double(i) * 2 * Double.pi / Double(n)
                let x = 1.3 * cos(a) + 0.08 * cos(2 * a)
                let y = side * (0.87 * sin(a) + 0.04 * sin(3 * a))
                let z = 0.16 * sin(2 * a) + 0.045 * cos(3 * a)
                rim.append([x, y, z])
                let j = (i + 1) % n
                indices += [UInt32(i), UInt32(n+i), UInt32(n+j), UInt32(j)]
            }
            let mesh = try MeshHandle.buildFromRaw(positions: rim + rim.map { $0 - [0, 0, 2 * side] },
                faceCornerCounts: Array(repeating: 4, count: n), faceVertexIndices: indices).get().mesh
            let object = SceneObject(name: "Duct \(n)", collectionID: scene.rootCollectionID,
                transform: Transform(translation: [2 * side, 0, 0]), kind: .mesh(.init(meshID: mesh.meshID)))
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.meshes[mesh.meshID] = mesh
            let ids = Set(mesh.vertices.prefix(n).map(\.id))
            var parts = MeshComponentSelection()
            parts.edges = Set(mesh.edges.filter { ids.contains($0.v0) && ids.contains($0.v1) }.map(\.id))
            selection.selectedObjectIDs.append(object.id)
            selection.focusComponents(on: object.id)
            selection.setComponents(parts, for: object.id)
            if n == 56 {
                broken = selection
                let gap = mesh.vertices[1].id
                parts.edges.subtract(mesh.edges.filter { $0.v0 == gap || $0.v1 == gap }.map(\.id))
                broken.setComponents(parts, for: object.id)
            }
        }
        scene.collections[scene.rootCollectionID]?.objectIDs = scene.objectOrder
        func save(_ snapshot: DocumentSnapshot, _ name: String) throws {
            _ = try PackageWriter().write(snapshot: snapshot, to: folder.appendingPathComponent(name + ".macpoly"))
        }
        try save(scene, "source")
        let editor = DocumentEditorState(initialSnapshot: scene)
        defer { editor.closeEvaluation() }
        func fill(_ input: SelectionState) {
            editor.setSelectionDirectly(input)
            editor.applyMeshOperation(.gridFill(span: 10, offset: -3, simple: false), label: "Fill ducts")
        }
        // Exercise the unavailable-device refusal, then simulate the state
        // notification a restored viewport would send. No device or view is created.
        fill(selection)
        try require(!editor.isMetalAvailable && !editor.canUndo && editor.snapshot == scene &&
                    editor.selection == selection && editor.statusBannerMessage != nil, "Expected unavailable-device refusal")
        editor.handleMetalDeviceState(available: true, message: nil)
        fill(selection)
        let filled = editor.snapshot
        try require(editor.canUndo && editor.selection.domain == .face && editor.selection.selectedObjectIDs == scene.objectOrder,
                    editor.statusBannerMessage ?? "No new face selection")
        let faces = editor.selection
        for (id, count) in zip(scene.objectOrder, [100, 180]) {
            guard let key = scene.objects[id]?.kind.meshData?.meshID, let old = scene.meshes[key], let new = filled.meshes[key]
            else { throw PolyCoreError.invalidOperation("Duct missing") }
            let added = Set(new.faces.map(\.id)).subtracting(old.faces.map(\.id))
            try require(added.count == count && editor.selection.components(for: id).faces == added, "Wrong new faces")
        }
        try save(filled, "native")
        _ = try editor.performUndoThrowing()
        try require(editor.snapshot == scene && editor.selection == selection && !editor.canUndo, "Undo did not restore rims")
        fill(broken)
        try require(broken.totalComponentCount == 94 && editor.selection == broken && editor.snapshot == scene &&
                    !editor.canUndo && editor.canRedo && editor.statusBannerMessage != nil, "Expected atomic refusal")
        _ = try editor.performRedoThrowing()
        try require(editor.snapshot == filled && editor.selection == faces, "Redo did not restore both patches")
        editor.applyMeshOperation(.shading(.shadeSmooth), label: "Mark the patch")
        for id in scene.objectOrder {
            guard let key = scene.objects[id]?.kind.meshData?.meshID, let mesh = editor.snapshot.meshes[key] else {
                throw PolyCoreError.invalidOperation("Missing marked mesh")
            }
            let smooth = Set(mesh.faces.filter { $0.flags & UInt32(PG_FACE_SMOOTH.rawValue) != 0 }.map(\.id))
            try require(smooth == faces.components(for: id).faces, "Shading must mark just the selected patch")
        }
        try save(editor.snapshot, "native-marked")
    }
}
