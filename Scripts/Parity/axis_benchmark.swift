import Foundation
import PolyCore

/// Time selection only on a regular grid. Verify every selected vertex outside the timer.
@main struct AxisBenchmark {
    static func main() throws {
        let mesh = MeshHandle.plane(width: 2, depth: 2, segX: 256, segZ: 256)
        var doc = DocumentSnapshot.makeEmpty()
        let object = SceneObject(name: "Sheet", collectionID: doc.rootCollectionID,
                                 kind: .mesh(.init(meshID: mesh.meshID)))
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.meshes[mesh.meshID] = mesh
        let vertices = mesh.vertices
        precondition(vertices.count == 66049)
        let left = vertices.first { $0.position.x == -1 && $0.position.z == 0 }!.id
        let center = vertices.first { $0.position.x == 0 && $0.position.z == 0 }!.id
        let right = vertices.first { $0.position.x == 1 && $0.position.z == 0 }!.id
        func measure(_ name: String, seeds: [UInt64], expected: Set<UInt64>,
                     operation: (inout SelectionState) throws -> Void) rethrows {
            var times = [Double]()
            for i in 0..<43 {
                var selection = SelectionState(mode: .edit, domain: .vertex, selectedObjectIDs: [object.id],
                    activeObjectID: object.id, selectedVertexIDs: Set(seeds), activeElementID: seeds[0])
                let start = DispatchTime.now().uptimeNanoseconds
                try operation(&selection)
                let elapsed = DispatchTime.now().uptimeNanoseconds - start
                precondition(selection.selectedVertexIDs == expected, name)
                if i >= 3 { times.append(Double(elapsed) / 1e6) }
            }
            times.sort()
            print(name, expected.count, String(format: "vertices, p50 %.3f ms, p95 %.3f ms",
                                                (times[19] + times[20]) / 2, times[37]))
        }
        try measure("Mirror", seeds: [left], expected: [right]) {
            try $0.selectMirror(in: doc, axis: 0, extend: false)
        }
        let half = Set(vertices.filter { $0.position.x >= 0 }.map(\.id))
        try measure("Side", seeds: [center], expected: half) {
            try $0.selectSideOfActive(in: doc, axis: 0, side: .positive)
        }
        let row = Set(vertices.filter { $0.position.z == 0 }.map(\.id))
        try measure("Shortest path", seeds: [left, right], expected: row) {
            try $0.selectShortestPath(in: doc)
        }
    }
}
