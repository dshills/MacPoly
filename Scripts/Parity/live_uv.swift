import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal

// The plane reads linear albedo for comparison with live_uv_blender.py.
// The optional sphere is a separate visual check of the raster path.
let sphere = CommandLine.arguments.contains("--sphere")
let fine = CommandLine.arguments.contains("--fine")
let size = sphere ? 768 : (fine ? 512 : 256)
let graph = MaterialProgram(nodes: [
    .init("uv", .uv), .init("u", .x, inputs: ["vector":"uv"]),
    .init("scale", .constant, value: .float(fine ? 96 : (sphere ? 16 : 8))),
    .init("tile", .checker, inputs: ["vector":"uv","scale":"scale"]),
    .init("ink", .constant, value: .color([0.009,0.025,0.07,1])),
    .init("teal", .constant, value: .color([0.01,0.6,0.53,1])),
    .init("gold", .constant, value: .color([1,0.32,0.04,1])),
    .init("mix", .ramp, inputs: ["a":"teal","b":"gold","factor":"u"]),
    .init("color", .ramp, inputs: ["a":"ink","b":"mix","factor":"tile"]),
    .init("rough", .constant, value: .float(sphere ? 0.27 : 1)),
    .init("one", .constant, value: .float(1)),
    .init("zero", .constant, value: .float(0)),
    .init("out", .principled, inputs: ["color":"color","metallic":"zero","roughness":"rough","opacity":"one"])
], output: "out")
let mesh = try sphere ? MeshHandle.uvSphere(radius: 1, segments: 160, rings: 80) : MeshHandle.buildFromRaw(positions: [[-1,-1,0],[1,-1,0],[1,1,0],[-1,1,0]],
    faceCornerCounts: [4], faceVertexIndices: [0,1,2,3], cornerUVs: [[0,0],[1,0],[1,1],[0,1]]).get().mesh
let material = MaterialResource(name: "Mosaic", shaderGraph: .init(program: graph))
var doc = DocumentSnapshot.makeEmpty()
let root = doc.rootCollectionID
let quad = SceneObject(name: "Panel", collectionID: root,
    kind: .mesh(.init(meshID: mesh.meshID,materialSlots: [material.id])))
let camera = SceneObject(name: "Camera", collectionID: root,
    transform: CameraMath.cameraWorldTransform(eye: sphere ? [1.2,0.75,3] : [0,0,2], target: .zero),
    kind: .camera(CameraData(projection: .orthographic(width: sphere ? 2.35 : 2))))
doc.meshes[mesh.meshID] = mesh
doc.materials[material.id] = material
doc.objects = [quad.id: quad, camera.id: camera]
doc.objectOrder = [quad.id, camera.id]
doc.collections[root]?.objectIDs = [quad.id, camera.id]
doc.renderSettings.activeCameraID = camera.id
if sphere { doc.environment.choose(.keyFillRim) }
let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, aspectRatio: 1)
guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
    fatalError("Hardware tracing is required for the Metal albedo benchmark")
}
if sphere {
    let renderer = try OffscreenRenderer(device: device)
    let output = try renderer.renderFrame(packet: packet, settings: .init(width: size, height: size,
        samplesPerPixel: 4, transparentBackground: false))
    try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(output.rgba8SRGBBytes), width: size, height: size,
        isSRGB: true, preserveAlpha: false).get().write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    exit(0)
}
let renderer = try MetalPathTracer(device: device)
let settings = PathTracerSettings(samplesPerPixel: 4, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
let plan = PathTraceTilePlan(width: size, height: size, tileSize: 128)
var pixels = [SIMD4<Float>](repeating: .zero, count: size * size)
for _ in 0..<6 {
    let start = DispatchTime.now().uptimeNanoseconds
    _ = try renderer.renderTiles(packet: packet, settings: settings, plan: plan) { tile in
        for y in 0..<tile.height {
            let dst = (y + tile.y) * size + tile.x, src = y * tile.width
            pixels[dst..<dst + tile.width] = tile.albedo[src..<src + tile.width]
        }
    }
    print("ms", Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
}
var bytes = Data()
for p in pixels {
    for k in 0..<3 { bytes.append(ColorService.linearToSRGB8(p[k])) }
    bytes.append(255)
}
try MeshHandle.encodeRGBA8ToPNG(rgba8: bytes, width: size, height: size, isSRGB: true, preserveAlpha: false)
    .get().write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
