// Compare a frozen frame, a fresh renderer and a fresh evaluation against a same-device reference.
// Build and run as documented in docs/PRODUCTION_WORKFLOWS.md.
import CryptoKit
import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage

@main enum MiraPlanes {
    struct Failure: Error { let reason: String }

    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("Mira diagnostic failed: \(error)\n".utf8))
            exit(1)
        }
    }

    static func run() throws {
        let args = CommandLine.arguments
        guard args.count == 5, let cycles = Int(args[4]), cycles > 0, cycles <= Int.max / 3,
              args[3].count == 64, args[3].allSatisfy(\.isHexDigit) else {
            throw Failure(reason: "Expected Source.macpoly, new directory, verified RGBA SHA-256, cycles")
        }
        let snapshot = try PackageReader().read(at: URL(fileURLWithPath: args[1])).snapshot
        guard let clip = snapshot.renderSettings.activeClipID, snapshot.clips[clip]?.name == "Mira Wave",
              let camera = snapshot.shotCamera(clipID: clip, frame: 40), snapshot.objects[camera]?.name == "Wrist detail" else {
            throw Failure(reason: "Expected the framed Mira Wave fixture")
        }
        let out = URL(fileURLWithPath: args[2], isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: false)
        let width = 768, height = 432
        let view = ViewportMetrics(boundsWidth: 768, boundsHeight: 432, drawableWidth: 768, drawableHeight: 432)
        func evaluate() -> RenderPacket {
            SceneEvaluator().evaluate(snapshot: snapshot, clipID: clip, frame: 40, quality: .full,
                                      cameraObjectID: camera, aspectRatio: Double(width) / Double(height))
        }
        let frozen = evaluate()
        let renderer = try OffscreenRenderer()
        var saved = [String: Data](), failures = 0
        func check<T>(_ name: String, _ values: [T], _ run: String, finite: Bool = true) throws {
            let bytes = values.withUnsafeBytes { Data($0) }
            if let baseline = saved[name] {
                guard bytes != baseline || !finite else { return }
                failures += 1
                print("Mismatch", name, run)
                try bytes.write(to: out.appendingPathComponent("\(name)-\(run)"))
            } else {
                saved[name] = bytes
                try bytes.write(to: out.appendingPathComponent(name))
                let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
                print(name, hash)
                guard finite, values.count == (name == "rgba" ? 4 : 1) * width * height,
                      name != "rgba" || hash == args[3].lowercased() else {
                    throw Failure(reason: "Invalid baseline for \(name)")
                }
            }
        }
        for cycle in 1...cycles {
            for mode in ["frozen", "renderer", "evaluation"] {
                try autoreleasepool {
                    let packet = mode == "evaluation" ? evaluate() : frozen
                    let gpu = mode == "renderer" ? try OffscreenRenderer() : renderer
                    let run = "\(cycle)-\(mode)"
                    try check("rgba", gpu.renderRGBA8SRGB(packet: packet, width: width, height: height), run)
                    try check("pick", gpu.renderObjectPickIDBuffer(packet: packet, viewport: view).ids, run)
                    for diagnostic: DiagnosticRenderMode in [.unlitBaseColor, .worldNormals, .none] {
                        let values = try gpu.renderDiagnosticLinear(packet: packet, width: width, height: height, mode: diagnostic)
                        let finite = values.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w.isFinite }
                        try check("raw-\(diagnostic.rawValue)", values, run, finite: finite)
                    }
                }
            }
        }
        print(cycles * 3, "iterations,", failures, "plane mismatches")
        if failures != 0 { exit(1) }
    }
}
