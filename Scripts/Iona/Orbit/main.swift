import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

let args = CommandLine.arguments
guard args.count >= 4 else { fatalError("orbitpass SOURCE.macpoly FOLDER NAME [--proof]") }
let dir = URL(fileURLWithPath: args[2], isDirectory: true)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let proof = args.contains("--proof")
let url = dir.appendingPathComponent(args[3] + ".macpoly")
let original = try PackageReader().read(at: URL(fileURLWithPath: args[1])).snapshot
guard let id = original.objects.values.first(where: { $0.name == "Iona" })?.id else {
    throw PolyCoreError.invalidOperation("Missing Iona")
}
var before = original
let close = try eyeCamera(&before, id)
var after = before
let aperture = try ProcessInfo.processInfo.environment["ORBIT_LANDMARKS"].map { path in
    try JSONDecoder().decode(Outlines.self, from: Data(contentsOf: URL(fileURLWithPath: path))).ratio()
}
try rebuild(&after, id, aperture: aperture)
fflush(stdout)
if !proof {
    _ = try PackageWriter().write(snapshot: after, to: url)
    let saved = try PackageReader().read(at: url).snapshot
    precondition(saved.semanticHash() == after.semanticHash() && saved.clips == original.clips)
    let previous = original.objects[id]!.kind.meshData!
    let current = saved.objects[id]!.kind.meshData!
    precondition(current.skinBinding == previous.skinBinding && current.shapeKeys.count == previous.shapeKeys.count + 4)
    for (a, b) in zip(previous.shapeKeys, current.shapeKeys) {
        var expected = a
        if ["eyeBlinkLeft", "eyeBlinkRight", "Photo eyes"].contains(a.name) { expected.vertexDeltas = b.vertexDeltas }
        precondition(expected == b)
    }
    after = saved
    print("Reopened", url.path)
}
if let baseline = ProcessInfo.processInfo.environment["ORBIT_BASELINE"] {
    _ = try PackageWriter().write(snapshot: before, to: URL(fileURLWithPath: baseline))
}
if args.contains("--save-only") { exit(0) }
let tracer = try MetalPathTracer(device: MTLCreateSystemDefaultDevice()!)
func shoot(_ scene: DocumentSnapshot, _ camera: ObjectID, _ name: String, _ frame: Int, _ width: Int, _ height: Int) throws {
    try autoreleasepool {
        var shot = scene
        shot.renderSettings.activeCameraID = camera
        let packet = SceneEvaluator().evaluate(snapshot: shot, clipID: shot.shownClip?.id, frame: frame,
            quality: .full, cameraObjectID: camera, aspectRatio: Double(width) / Double(height))
        precondition(!packet.hasBlockingErrors)
        let film = try tracer.renderFrame(packet: packet, width: width, height: height,
            settings: .init(samplesPerPixel: proof ? 24 : 64, maxBounces: 3, enableDenoiser: true))
        try film.pngData.write(to: dir.appendingPathComponent(name + ".png"))
        print(name); fflush(stdout)
    }
}
for (s, prefix) in [(before, "Before-"), (after, "")] {
    try shoot(s, close, prefix + "Eyes", 0, proof ? 880 : 1200, proof ? 352 : 480)
}
try shoot(after, close, "Blink", 36, 840, 336)
if !proof {
    for (tag, label) in [("01 ", "Front"), ("02 ", "Turn")] {
        let camera = before.objects.values.first { $0.name.hasPrefix(tag) && $0.kind.cameraData != nil }!.id
        for (s, prefix) in [(before, "Before-"), (after, "")] {
            try shoot(s, camera, prefix + label, 0, 896, 1120)
        }
    }
}
