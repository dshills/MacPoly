import AppKit
import Foundation
import MetalKit
import PolyCore
import PolyEvaluation
import PolyMetal

func grid(_ count: Int) -> DocumentSnapshot {
  let root = CollectionID()
  let mesh = MeshHandle.cube(size: SIMD3(repeating: 0.15))
  let objects = (0..<count).map { i in
    let pos = SIMD3(Double(i % 64) * 0.2 - 6.4, 0.0, Double(i / 64) * 0.2 - 6.4)
    return SceneObject(
      id: ObjectID(), name: "Cube", collectionID: root, transform: Transform(translation: pos),
      kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
  }
  let ids = objects.map(\.id)
  return DocumentSnapshot(
    rootCollectionID: root,
    collections: [root: CollectionNode(id: root, name: "Grid", objectIDs: ids)],
    objects: Dictionary(uniqueKeysWithValues: objects.map { ($0.id, $0) }), objectOrder: ids,
    meshes: [mesh.meshID: mesh])
}

// Keep a reference to one drawable for pixel verification outside the timed region.
final class OrbitView: MTKView {
  var captured: (any CAMetalDrawable)?
  override var currentDrawable: (any CAMetalDrawable)? {
    let next = super.currentDrawable
    if let next { captured = next }
    return next
  }
}

@MainActor
func run() throws {
  NSApplication.shared.setActivationPolicy(.prohibited)
  let solid = CommandLine.arguments.contains("--solid")
  var scene = grid(solid ? 1 : 4096)
  if solid {
    let id = scene.meshes.keys.first!
    scene.meshes[id] = .sinusoidGrid(id: id, quadsX: 500, quadsZ: 250, sizeX: 20,
                                      sizeZ: 10, amplitude: 0.15, seed: 421)
    scene.objects[scene.objectOrder.first!]!.transform = .identity
  }
  // All 40 viewpoints use the same scene and quality. Wait for every
  // submission on the same queue. This is not a display cadence test.
  let evaluator = SceneEvaluator()
  var packet = evaluator.evaluate(snapshot: scene)
  let device = MTLCreateSystemDefaultDevice()!
  let renderer = MetalViewportRenderer(device: device)
  let queue = renderer.commandQueue!
  let view = OrbitView(frame: NSRect(x: 0, y: 0, width: 1920, height: 1080), device: device)
  renderer.attach(to: view)
  if solid { renderer.shadingMode = .solid }
  view.autoResizeDrawable = false
  view.drawableSize = CGSize(width: 1920, height: 1080)

  var evaluation = [Double]()
  var completed = [Double]()
  for i in -5..<40 {
    autoreleasepool {
      let a = Double(i) * 2 * Double.pi / 40
      let camera = CameraOverride.lookAt(eye: [sin(a) * 23, 16, cos(a) * 23], target: .zero)
      view.captured = nil
      let start = DispatchTime.now().uptimeNanoseconds
      #if BASELINE
        packet = evaluator.evaluate(snapshot: scene, cameraOverride: camera)
      #else
        packet = evaluator.reproject(packet, cameraOverride: camera)
      #endif
      let submitted = DispatchTime.now().uptimeNanoseconds
      renderer.currentPacket = packet
      view.draw()
      let fence = queue.makeCommandBuffer()!
      fence.commit()
      fence.waitUntilCompleted()
      let end = DispatchTime.now().uptimeNanoseconds
      precondition(
        fence.status == .completed && renderer.diagnostics().renderedFrameCount == UInt64(i + 6))
      precondition(!packet.hasBlockingErrors && packet.instances.count == (solid ? 1 : 4096))
      if solid { precondition(packet.stats.visibleTriangleCount == 250_000) }
      if i >= 0 {
        evaluation.append(Double(submitted - start) / 1e6)
        completed.append(Double(end - start) / 1e6)
      }
    }
  }
  let reference = SceneEvaluator(mode: .reference).evaluate(
    snapshot: scene,
    cameraOverride:
      .lookAt(
        eye: [sin(39 * 2 * Double.pi / 40) * 23, 16, cos(39 * 2 * Double.pi / 40) * 23],
        target: .zero))
  precondition(packet.differences(from: reference).isEmpty)
  let texture = view.captured!.texture
  precondition(texture.width == 1920 && texture.height == 1080)
  let bytes = 1920 * 1080 * 4
  let read = device.makeBuffer(length: bytes, options: .storageModeShared)!
  let command = queue.makeCommandBuffer()!
  let blit = command.makeBlitCommandEncoder()!
  blit.copy(
    from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
    sourceSize: MTLSize(width: 1920, height: 1080, depth: 1), to: read, destinationOffset: 0,
    destinationBytesPerRow: 1920 * 4, destinationBytesPerImage: bytes)
  blit.endEncoding()
  command.commit()
  command.waitUntilCompleted()
  precondition(command.status == .completed)
  let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
  try Data(bytes: read.contents(), count: bytes).write(
    to: folder.appendingPathComponent("orbit.bgra"))
  try JSONEncoder().encode(["evaluation": evaluation, "throughGPU": completed])
    .write(to: folder.appendingPathComponent("orbit.json"))
  func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    return (sorted[19] + sorted[20]) / 2
  }
  print(
    solid ? "250k solid triangles," : "4096 cubes,", "40 camera changes, 1920×1080 offscreen, median ms",
    "CPU", median(evaluation), "through GPU fence", median(completed))
}
try run()
