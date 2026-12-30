import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage

/// Same camera and pose as Proof.swift. An optional orbit holds the pose
/// still, so differences during the move come from the camera alone.
@main struct LookProof {
    static func main() throws {
        let args = CommandLine.arguments
        let loaded = try PackageReader().read(at: URL(fileURLWithPath: args[1]))
        let base = loaded.snapshot
        let folder = URL(fileURLWithPath: args[2], isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let clip = base.shownClip!
        let face = base.objectOrder.first { PortraitProportions(in: base, portrait: $0) != nil }!
        let original = base.semanticHash()
        let film = try StudioPortraitFilm.preview(in: base, portrait: face)
        let renderer = try OffscreenRenderer()
        let evaluator = SceneEvaluator()
        func camera(_ name: String) -> ObjectID {
            base.objects.values.first { $0.kind.cameraData != nil && $0.name == name }!.id
        }
        func shot(_ scene: DocumentSnapshot, from id: ObjectID, frame: Int, to filename: String) throws {
            try autoreleasepool {
                let packet = evaluator.evaluate(snapshot: scene, clipID: clip.id, frame: frame,
                                                quality: .full, cameraObjectID: id, aspectRatio: 0.8)
                let warnings = Set(packet.diagnostics.map(\.code))
                guard !packet.hasBlockingErrors, warnings.subtracting(["MATERIAL_APPROXIMATION"]).isEmpty,
                      packet.activeCamera.objectID == id else {
                    throw PolyCoreError.invalidOperation("Check camera and evaluation diagnostics \(warnings).")
                }
                let image = try renderer.renderFrame(packet: packet,
                    settings: RenderSettings(width: 512, height: 640, samplesPerPixel: 4))
                try image.pngData.write(to: folder.appendingPathComponent(filename + ".png"), options: .withoutOverwriting)
            }
        }
        if args.contains("--orbit") {
            let front = camera("Front")
            for i in 0..<96 {
                let t = 2 * Double.pi * Double(i) / 96
                let orbit = StudioPortraitOrbit(yaw: 42 * sin(t), pitch: 4 - 4 * cos(t), zoom: 0.92)
                try shot(orbit.preview(in: film, camera: front, clipID: clip.id),
                         from: front, frame: 30, to: String(format: "%03d", i))
            }
        } else {
            let id = camera("Portrait • motion")
            try shot(base, from: id, frame: 30, to: "Scene")
            try shot(film, from: id, frame: 30, to: "Film")
        }
        precondition(base.semanticHash() == original && !loaded.requiresRepair)
        print("PASS", base.name, original)
    }
}
