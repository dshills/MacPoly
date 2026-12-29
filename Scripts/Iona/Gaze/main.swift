import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage

let args = CommandLine.arguments
guard args.count >= 8, let view = Int(args[3]), views.indices.contains(view),
    let w = Int(args[4]), let h = Int(args[5]), w > 0, h > 0,
    let spp = Int(args[6]), spp > 0, args.dropFirst(7).allSatisfy({ Int($0) != nil }),
    view == 3 || args.count == 8
else {
    throw fail("gazeshots SOURCE.macpoly FOLDER VIEW(0...4) WIDTH HEIGHT SAMPLES FRAME [ARC_FRAMES...]")
}
guard let device = MTLCreateSystemDefaultDevice() else {
    throw fail("Metal is required for the portrait study.")
}
var scene = try PackageReader().read(at: URL(fileURLWithPath: args[1])).snapshot
if !scene.objects.values.contains(where: { $0.name == views[0] }) { try frameCameras(&scene) }
let dir = URL(fileURLWithPath: args[2])
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
guard let clip = scene.renderSettings.activeClipID,
    let camera = scene.objects.values.first(where: { $0.name == views[view] })?.id
else {
    throw fail("Missing motion or camera.")
}
let tracer = try MetalPathTracer(device: device)
let evaluator = SceneEvaluator()
for f in args.dropFirst(7).map({ Int($0)! }) {
    try autoreleasepool {
        let url = dir.appendingPathComponent(
            view == 3
                ? String(format: "Frame-%04d.png", f)
                : ["Front", "Three", "Side", "Arc", "Eyes"][view] + ".png")
        guard !FileManager.default.fileExists(atPath: url.path) else { throw fail("Existing frame") }
        let t = Date()
        let packet = evaluator.evaluate(
            snapshot: scene, clipID: clip, frame: f, quality: .full, cameraObjectID: camera,
            aspectRatio: Double(w) / Double(h))
        print(
            "pose", view, f, packet.activeCamera.name, packet.activeCamera.position,
            packet.stats.visibleTriangleCount, Set(packet.diagnostics.map(\.code)))
        print(packet.lights.filter { $0.intensity > 0 }.map { ($0.name, $0.intensity) })
        fflush(stdout)
        guard !packet.hasBlockingErrors, packet.activeCamera.name == views[view] else {
            throw fail("Camera or scene error")
        }
        let image = try tracer.renderFrame(
            packet: packet, width: w, height: h,
            settings: .init(samplesPerPixel: spp, maxBounces: view == 3 ? 3 : 4, enableDenoiser: true))
        try image.pngData.write(to: url, options: .atomic)
        print("rendered", url.lastPathComponent, Date().timeIntervalSince(t))
        fflush(stdout)
    }
}
