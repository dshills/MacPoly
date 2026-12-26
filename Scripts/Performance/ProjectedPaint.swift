import Foundation
import PolyCore
import simd

// Screen-space stroke through MacPoly's surface projection and layered preview.
// Use the same plane, size, radius, nominal spacing and 400 inputs in projected_paint_blender.py.
// The native programs choose their own falloff, undo and compositing implementations.
// Neither timing includes displaying a frame, reading back a picture, or writing a project.

func projected() throws {
  let mesh = try MeshHandle.buildFromRaw(
    positions: [[-1, -1, 0], [1, -1, 0], [1, 1, 0], [-1, 1, 0]], faceCornerCounts: [4],
    faceVertexIndices: [0, 1, 2, 3], cornerUVs: [[0, 0], [1, 0], [1, 1], [0, 1]]
  ).get().mesh
  let surface = try PaintSurface(
    mesh: mesh, transform: matrix_identity_double4x4, width: 2048, height: 2048, isTiled: false)
  let compositor = PaintCompositor(images: [:])
  var clay = MaterialResource(name: "Clay")
  clay.baseColorFactor = [0.07, 0.10, 0.15, 1]
  var stack = try PaintStack.start(
    for: clay, images: [:], renderUVLayer: mesh.renderUVLayerID, tiles: [1001], size: 2048)
  stack = try stack.applying(.add(PaintLayer(name: "Color")))
  _ = try surface.prepare(slot: 0)
  let view = PaintView(
    viewProjection: simd_double4x4(rows: [
      [1, 0, 0, 0], [0, 1, 0, 0], [0, 0, -0.1, 0.5], [0, 0, 0, 1],
    ]), size: [900, 900])!
  var brush = PaintBrush()
  brush.radius = 40
  brush.spacing = 0.1
  brush.pressureSizes = false
  let maps = try compositor.rehearse(stack, values: brush.values)!.maps
  var times = [Double]()
  var old: [UInt8]?
  for trial in 0..<6 {
    brush.values = PaintValues(color: trial % 2 == 1 ? [0.75, 0.05, 0.01] : [0.04, 0.03, 0.8])
    let start = ContinuousClock.now
    let stroke = try PaintStroke(
      stack: stack, layer: stack.layers[0].id, surface: surface, slot: 0, compositor: compositor,
      brush: brush, view: view, maps: maps)
    var bytes = 0
    for i in 0..<400 {
      let t = Double(i) / 400
      try stroke.move(to: [150 + 600 * t, 450 + 150 * sin(9 * t)])
      for r in stroke.takePreviewRegions() { bytes += r.bytes.count }
    }
    stack = try stroke.result()
    times.append((ContinuousClock.now - start) / .milliseconds(1))
    precondition(bytes > 0)
    let change = try compositor.change(
      "Stroke", materialID: clay.id, name: clay.name, from: nil, to: stack, images: [:])
    let id = change.after!.maps[.color]![1001]!
    let color = change.images.first { $0.id == id }!
    let rgba = try PaintPicture(color).rgba
    if let old {
      let changed = stride(from: 0, to: rgba.count, by: 4).reduce(0) {
        $0 + (rgba[$1] != old[$1] ? 1 : 0)
      }
      precondition(300_000 < changed && changed < 600_000)
      print("Changed red texels", changed)
    }
    old = rgba
    print("STROKE", trial, times.last!, bytes, color.sha256)
  }
  print(
    "MACPOLY 2048 px, 400 input points, projected color, warm median ms",
    times.dropFirst().sorted()[2])
}

func sculpt() throws {
  let id = MeshID(rawValue: UUID(uuidString: "6B1D1C52-1F6B-4D53-9C0E-2F0B7B6B7A01")!)
  let cage = MeshHandle.cube(id: id)
  let sculpt = try MultiresSculpt(cage: cage, levels: 6)
  precondition(sculpt.activeMesh.vertices.count == 24_578)
  let brush = MultiresBrush(kind: .draw, radius: 0.16, strength: 0.01, symmetryX: true)
  var times = [Double]()
  for _ in 0..<6 {
    let session = try MultiresSession(sculpt: sculpt, cage: cage)
    let start = ContinuousClock.now
    for i in 0..<300 {
      let t = Double(i) / 300
      let axis = simd_normalize(SIMD3<Double>(0.5 * t - 0.08, 0.16 * sin(9 * t), 1))
      try session.dab(brush: brush, sample: SculptSample(position: axis * 0.84, normal: axis))
    }
    times.append((ContinuousClock.now - start) / .milliseconds(1))
    let result = try session.finish()
    precondition(!result.current!.patches.isEmpty)
    print(
      "SCULPT", times.last!, result.current!.patches.count, result.record.memoryBytes,
      result.activeMesh.contentHashHex)
  }
  print("SCULPT 300 dabs 6 levels, warm median ms", times.dropFirst().sorted()[2])
}
try projected()
try sculpt()
