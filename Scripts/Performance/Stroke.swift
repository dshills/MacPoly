import Foundation
import PolyCore

// Measure mouse-up through a real sparse history commit. Exclude pointer motion,
// scene evaluation and presentation. Include a seam gutter and a verification
// pass after each transaction. The first dab starts from an uncached texture.
func timed(_ action: () throws -> Void) rethrows -> Double {
    let start = DispatchTime.now().uptimeNanoseconds
    try action()
    return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
}

func run() throws {
    var doc = DocumentSnapshot.makeDefault(name: "Stroke")
    let object = doc.objectOrder.first { doc.objects[$0]?.kind.meshData != nil }!
    var data = doc.objects[object]!.kind.meshData!
    let image = try TexturePaintCanvas(width: 4096, height: 4096).makeImageResource().get()
    let binding = TextureBinding(imageID: image.id)
    let material = MaterialResource(name: "Paint", baseColorTexture: binding)
    doc.images[image.id] = image
    doc.materials[material.id] = material
    data.materialSlots = [material.id]
    doc.objects[object]?.kind = .mesh(data)
    let mesh = doc.meshes[data.meshID]!
    let history = TransactionHistory(initialSnapshot: doc, budgetBytes: 8 << 20)
    var commits: [Double] = [], undo: [Double] = [], redo: [Double] = []
    var hashes: [String] = []
    for i in 0...5 {
        try autoreleasepool {
            let before = history.currentSnapshot.images
            let stroke = try TilePaintStroke(binding: binding, images: before)
            let brush = PaintBrushSettings(color: SIMD4(1,0.5,0.25,1), radiusPixels: 48, strength: 1)
            let center = SIMD2<Float>(0.4 + 0.04 * Float(i), 0.5)
            try stroke.paint(to: center, brush: brush)
            let finish = try timed {
                try stroke.bleed(mesh: mesh)
                let edits = try stroke.patches()
                precondition(!edits.isEmpty && history.commit(command: .paintTiles(objectID: object, patches: edits)).isCommitted)
            }
            let after = history.currentSnapshot.images
            let expected = try stroke.preview()
            precondition(after == expected && after != before)
            hashes.append(after[image.id]!.sha256)
            let back = try timed { _ = try history.undo().get() }
            precondition(history.currentSnapshot.images == before)
            let again = try timed { _ = try history.redo().get() }
            precondition(history.currentSnapshot.images == after)
            if i == 0 {
                print("First commit ms", finish)
            } else {
                commits.append(finish)
                undo.append(back)
                redo.append(again)
            }
        }
    }
    print("Warm median ms, commit", commits.sorted()[2], "undo", undo.sorted()[2], "redo", redo.sorted()[2])
    print("History bytes", history.totalHistoryBytes)
    try hashes.joined(separator: "\n").write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
}

try run()
