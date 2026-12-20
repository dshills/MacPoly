import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage

let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
var scene = DocumentSnapshot.makeEmpty(name: "Surface patches")
let kinds: [MaterialPreset] = [.cutout, .continuous, .metal, .anisotropy, .glass, .subsurface, .volume]
let mesh = MeshHandle.plane(width: 1, depth: 1, segX: 1, segZ: 1)
scene.meshes[mesh.meshID] = mesh
let resolution = 32
var expected: [String: [[Double]]] = [:]
for (index, kind) in kinds.enumerated() {
    var graph = kind.graph()
    // Change the gain in a shared body, once for both roughness and finish.
    graph.program?.groups[0].nodes[1].value = .float(0.5)
    var material = MaterialResource(name: kind.rawValue, alphaMode: kind.alphaMode, shaderGraph: graph)
    let ir = try MaterialIR.compile(material: material)
    let middle = ir.evaluate(uv: SIMD2(repeating: 0.5))
    guard abs(middle.roughness - 0.175) < 1e-6,
          kind != .anisotropy || abs(middle.anisotropy - 0.4) < 1e-6 else {
        throw ExchangeError.invalidInput("Shared finish did not propagate.")
    }
    expected[kind.rawValue] = (0..<resolution).map { x in
        let sample = ir.evaluate(uv: SIMD2((Double(x) + 0.5) / Double(resolution), 0.5))
        return [sample.baseColor.x, sample.baseColor.y, sample.baseColor.z,
                sample.opacity, sample.roughness, sample.metallic]
    }
    let maps = try ShaderGraphCompiler.bakeMaterial(material, images: [:], width: resolution, height: resolution)
    let color = ImageResource(name: "\(kind.rawValue)_Color", format: .png, width: resolution, height: resolution,
                              encodedBytes: maps.baseColorPNG)
    let packed = ImageResource(name: "\(kind.rawValue)_ORM", format: .png, width: resolution, height: resolution,
                               encodedBytes: maps.metallicRoughnessPNG)
    scene.images[color.id] = color
    scene.images[packed.id] = packed
    material.baseColorTexture = TextureBinding(imageID: color.id)
    material.metallicRoughnessTexture = TextureBinding(imageID: packed.id)
    material.baseColorFactor = .one
    material.metallicFactor = 1
    material.roughnessFactor = 1
    material.shaderGraph?.program?.baked = true
    scene.materials[material.id] = material
    let object = SceneObject(name: kind.rawValue, collectionID: scene.rootCollectionID,
        childOrder: index, transform: Transform(translation: SIMD3(Double(index - 3) * 1.15, 0, 0)),
        kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
    scene.objects[object.id] = object
    scene.objectOrder.append(object.id)
    scene.collections[object.collectionID]?.objectIDs.append(object.id)
}
let package = dir.appendingPathComponent("Surface.macpoly")
_ = try PackageWriter().write(snapshot: scene, to: package)
let reopened = try PackageReader().read(at: package).snapshot
guard !reopened.isReadOnly, reopened.materials == scene.materials else {
    throw ExchangeError.invalidInput("Reopening changed the material graph or map bindings.")
}
let glb = try exportGLB(snapshot: reopened, options: .init(approvedLosses: [.lighting, .materials]))
try glb.data.write(to: dir.appendingPathComponent("Surface.glb"))
let read = try importGLB(data: glb.data).snapshot
for kind in kinds {
    guard let material = read.materials.values.first(where: { $0.name == kind.rawValue }),
          material.alphaMode == kind.alphaMode else {
        throw ExchangeError.invalidInput("GLB changed coverage on \(kind.rawValue).")
    }
}
let usdPreflight = USDExporter.preflightUSDExport(snapshot: reopened)
guard usdPreflight.requiredLossCodes.contains(.materials) else {
    throw ExchangeError.invalidInput("Unsupported USD projections need material approval.")
}
let usd = try USDExporter.exportUSDA(snapshot: reopened, options: .init(approvedLosses: [.materials]))
try usd.usdaString.write(to: dir.appendingPathComponent("Surface.usda"), atomically: true, encoding: .utf8)
try FileManager.default.createDirectory(at: dir.appendingPathComponent("textures"), withIntermediateDirectories: true)
for (path, bytes) in usd.textures { try bytes.write(to: dir.appendingPathComponent(path)) }
try JSONEncoder().encode(expected).write(to: dir.appendingPathComponent("expected.json"))
print("Reopened \(scene.materials.count) editable materials and verified GLB alpha modes.")
