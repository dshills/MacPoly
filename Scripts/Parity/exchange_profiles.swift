import Foundation
import PolyCore
import PolyExchange
import simd

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let approvals = Set(ExchangeLossCode.allCases)
var scene = DocumentSnapshot.makeEmpty(name: "Window")
let parent = SceneObject(name: "Reflected", collectionID: scene.rootCollectionID,
    transform: Transform(translation: SIMD3(3,2,4), scale: SIMD3(-1,1,1)), kind: .empty)
let glass = MaterialResource(name: "Amber", baseColorFactor: SIMD4(0.8,0.3,0.1,0.6), alphaMode: .blend)
scene.materials[glass.id] = glass
let mesh = MeshHandle.cube(size: SIMD3(2,1,0.5))
let panel = SceneObject(name: "Pane", collectionID: scene.rootCollectionID, parentID: parent.id,
    transform: Transform(translation: SIMD3(1,0,0)), kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [glass.id])))
scene.objects = [panel.id:panel,parent.id:parent]
scene.objectOrder = [parent.id,panel.id]
let sceneRoot = scene.rootCollectionID
scene.collections[sceneRoot]?.objectIDs = [parent.id,panel.id]
scene.meshes[mesh.meshID] = mesh
scene.meshNames[mesh.meshID] = "Glass"
func save(_ snapshot: DocumentSnapshot, _ title: String, _ format: ExchangeFormat) throws {
    let file = folder.appendingPathComponent(title + "." + format.rawValue)
    let preflight = ExchangeRegistry.preflight(format, snapshot: snapshot, sidecars: format == .obj)
    guard !preflight.isBlocked else { throw ExchangeError.blocked(preflight) }
    try ExchangeRegistry.write(format, snapshot: snapshot, to: file,
        approved: preflight.requiredLossCodes, sidecars: format == .obj)
    let result = try ExchangeRegistry.read(format, from: file, authorizedRoot: folder)
    guard result.snapshot.meshes.count == snapshot.meshes.count else {
        throw ExchangeError.invalidInput("Missing geometry on reimport of " + file.lastPathComponent)
    }
    if title == "Pane" {
        let center = (result.bounds.max + result.bounds.min) / 2
        guard simd_distance(center, SIMD3(2,2,4)) < 1e-4 else {
            throw ExchangeError.invalidInput("Reflected center changed in \(file.lastPathComponent): \(center)")
        }
    } else {
        guard !result.snapshot.skeletons.isEmpty,
            result.snapshot.objects.values.contains(where: { $0.kind.meshData?.shapeKeys.count == 1 }) else {
            throw ExchangeError.invalidInput("Skin or morph target was lost in " + file.lastPathComponent)
        }
    }
}
for format in [ExchangeFormat.glb,.gltf,.obj,.usda,.usd,.usdc,.usdz] { try save(scene, "Pane", format) }
var wider = scene
wider.objects[panel.id]?.transform.scale.x = 2
_ = try USDLayerExchange.writeVariants([.init(name: "Pane", snapshot: scene),.init(name: "Wide", snapshot: wider)],
    selected: "Wide", to: folder.appendingPathComponent("Design.usda"), options: .init(approvedLosses: approvals))

var rig = DocumentSnapshot.makeEmpty(name: "Arm")
let arm = MeshHandle.cube(size: SIMD3(0.5,2,0.5))
let skeleton = SkeletonResource.makeTwoBoneRig(name: "Rig", origin: SIMD3(0,-1,0), upperLength: 1, lowerLength: 1)
let binding = MeshSkinBinding.computeAutomaticWeights(mesh: arm, meshWorldMatrix: matrix_identity_double4x4, skeleton: skeleton)
let flex = ShapeKey(name: "Flex", weight: 0.25, vertexDeltas: [arm.vertices[0].id: SIMD3(0.125,0,0)])
let limb = SceneObject(name: "Limb", collectionID: rig.rootCollectionID,
    kind: .mesh(.init(meshID: arm.meshID, materialSlots: [nil], skinBinding: binding, shapeKeys: [flex])))
rig.meshes[arm.meshID] = arm
rig.meshNames[arm.meshID] = "Arm"
rig.skeletons[skeleton.id] = skeleton
rig.objects[limb.id] = limb
rig.objectOrder = [limb.id]
let rigRoot = rig.rootCollectionID
rig.collections[rigRoot]?.objectIDs = [limb.id]
for format in [ExchangeFormat.glb,.gltf] { try save(rig, "Arm", format) }
