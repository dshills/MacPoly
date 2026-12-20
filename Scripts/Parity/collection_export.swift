import Foundation
import PolyCore
import PolyStorage
import PolyExchange

let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let scene = DocumentSnapshot.makeEmpty(name: "Collection exports")
let item = CollectionID(), child = CollectionID()
let amber = MaterialResource(name: "Amber", baseColorFactor: [0.9, 0.35, 0.04, 1])
let excluded = MaterialResource(name: "ExcludedSlate", baseColorFactor: [0.15, 0.2, 0.35, 1])
let mesh = MeshHandle.cube(size: [2, 2, 2])
func cube(_ name: String, in collection: CollectionID, x: Double, parent: SceneObject? = nil,
          render: Bool = true, material: MaterialResource = amber) -> SceneObject {
    SceneObject(name: name, collectionID: collection, parentID: parent?.id,
                transform: .init(translation: [x, 0, 0]), renderVisible: render,
                kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
}
// The external parent contributes its transform only. An out-of-collection
// child of the selected object must not be pulled in by subtree expansion.
let anchor = cube("Anchor", in: scene.rootCollectionID, x: 10, material: excluded)
let fixture = cube("Fixture", in: item, x: 1, parent: anchor)
let detail = cube("Detail", in: child, x: 4)
let outsider = cube("Outsider", in: scene.rootCollectionID, x: -8, parent: fixture, material: excluded)
let hidden = cube("Hidden", in: item, x: 30, render: false, material: excluded)
let commands: [DocumentCommand] = [
    .createCollection(name: "Product", id: item), .createCollection(name: "Detail", parentID: item, id: child),
    .createMaterial(material: amber), .createMaterial(material: excluded),
    .addObject(object: anchor, mesh: mesh), .addObject(object: fixture),
    .addObject(object: detail), .addObject(object: outsider), .addObject(object: hidden)
]
let doc = try DocumentReducer.apply(command: .batch(commands: commands, label: "Build fixture"), to: scene, selection: .init()).get().snapshot
_ = try PackageWriter().write(snapshot: doc, to: out.appendingPathComponent("sample.macpoly"))
let recipe = CollectionExportRecipe(jobs: [
    .init(collection: "Product", stem: "Complete", format: .glb),
    .init(collection: item.uuidString, stem: "Direct", format: .gltf, descendants: false),
    .init(collection: "Product", stem: "Complete", format: .obj, sidecars: true),
    .init(collection: "Product", stem: "Direct", format: .usda, descendants: false),
    .init(collection: "Product", stem: "Selected", format: .usdz, only: [detail.id])
])
try recipe.encoded().write(to: out.appendingPathComponent("jobs.json"), options: .withoutOverwriting)
