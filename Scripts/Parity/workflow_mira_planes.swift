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
        let triangle = args.count == 6 && args[5] == "--triangle"
        let shading = triangle || (args.count == 6 && args[5] == "--shading")
        guard args.count == 5 || shading, let cycles = Int(args[4]), cycles >= (shading ? 2 : 1), cycles <= Int.max / 3,
              args[3].count == 64, args[3].allSatisfy(\.isHexDigit) else {
            throw Failure(reason: "Expected Source.macpoly, new directory, verified RGBA SHA-256, cycles [--shading | --triangle]")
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
        if shading {
            return try checkShading(frozen, renderer: renderer, output: out, reference: args[3], cycles: cycles, triangle: triangle)
        }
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

    /// Orthographic Mira control only. For these unperturbed normals the two offsets
    /// recover the triangle's affine slope over half a pixel, including at silhouettes.
    /// Never substitute this for mapped or artist-smoothed normals in other shots.
    static func triangleShader(_ source: String) throws -> String {
        guard let layout = source.range(of: "struct MeshVaryings {"),
              let vertex = source.range(of: "vertex MeshVaryings mesh_vertex_instanced("),
              let fragment = source.range(of: "fragment float4 pbr_fragment_instanced("),
              let surface = source.range(of: "float3 color = animeSurface(look, baseColor.rgb"),
              layout.upperBound < vertex.lowerBound, vertex.upperBound < fragment.lowerBound,
              fragment.upperBound < surface.lowerBound else {
            throw Failure(reason: "Unexpected surface shader layout")
        }
        let inputs = source[layout.lowerBound..<vertex.lowerBound]
            .replacingOccurrences(of: "MeshVaryings", with: "TriangleInputs")
            .replacingOccurrences(of: "float3 worldNormal;",
                                  with: "interpolant<float3, interpolation::perspective> worldNormal;")
        let body = source[fragment.lowerBound..<surface.lowerBound]
            .replacingOccurrences(of: "MeshVaryings in", with: "TriangleInputs in")
            .replacingOccurrences(of: "in.worldNormal", with: "in.worldNormal.interpolate_at_center()")
        let sample = """
        const float3 c = in.worldNormal.interpolate_at_center();
        const float3 dx = 2.0f * (in.worldNormal.interpolate_at_offset(float2(0.75f,0.5f))
                               - in.worldNormal.interpolate_at_offset(float2(0.25f,0.5f)));
        const float3 dy = 2.0f * (in.worldNormal.interpolate_at_offset(float2(0.5f,0.75f))
                               - in.worldNormal.interpolate_at_offset(float2(0.5f,0.25f)));
        const float3 fallback = float3(0,1,0);
        const float3 center = safeNormalize(c, fallback);
        const float3 x = safeNormalize(c + ((uint(in.position.x)&1u) ? -dx : dx), fallback);
        const float3 y = safeNormalize(c + ((uint(in.position.y)&1u) ? -dy : dy), fallback);
        const float triangleWidth = length(abs(x - center) + abs(y - center));

        """
        let width = "length(fwidth(n))"
        let tail = String(source[surface.lowerBound...])
        guard tail.components(separatedBy: width).count == 2 else {
            throw Failure(reason: "Missing unique drawn width input")
        }
        var result = String(source[..<vertex.lowerBound]) + inputs
        result += source[vertex.lowerBound..<fragment.lowerBound]
        result += body + sample + tail.replacingOccurrences(of: width, with: "triangleWidth")
        return result
    }

    static func checkShading(_ packet: RenderPacket, renderer: OffscreenRenderer, output: URL,
                             reference: String, cycles: Int, triangle: Bool) throws {
        let stock = try renderer.renderRGBA8SRGB(packet: packet, width: 768, height: 432)
        try Data(stock).write(to: output.appendingPathComponent("stock"))
        let hash = SHA256.hash(data: stock).map { String(format: "%02x", $0) }.joined()
        guard hash == reference.lowercased() else { throw Failure(reason: "Invalid baseline for rgba") }

        let source = ShaderSources.macPolyShadersMSL
        let marker = "float3 color = animeSurface(look, baseColor.rgb"
        guard source.components(separatedBy: marker).count == 2 else {
            throw Failure(reason: "Expected one drawn surface shading call")
        }
        var failures = 0
        let shaders: [(String, String)]
        if triangle {
            shaders = [("triangle", try triangleShader(source))]
        } else {
            shaders = [("normal", "in.worldNormal * 0.5f + 0.5f"), ("width", "float3(length(fwidth(n)))")]
                .map { name, expression in
                    (name, source.replacingOccurrences(of: marker, with: "return float4(\(expression), 1.0f);\n        " + marker))
                }
        }
        for (name, variant) in shaders {
            let folder = output.appendingPathComponent(name + ".bundle")
            let resources = folder.appendingPathComponent("Contents/Resources")
            try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": "local.macpoly.probe." + UUID().uuidString, "CFBundlePackageType": "BNDL"]
            try PropertyListEncoder().encode(info).write(to: folder.appendingPathComponent("Contents/Info.plist"))
            try variant.write(to: resources.appendingPathComponent("MacPolyShaders.metal"), atomically: true, encoding: .utf8)
            guard let bundle = Bundle(url: folder) else { throw Failure(reason: "Missing diagnostic bundle") }
            let pipelines = try PipelineCatalog(device: renderer.device, bundle: bundle)
            guard pipelines.libraryOrigin == .bundleMetalSource else {
                throw Failure(reason: "Diagnostic shader did not load for \(name)")
            }
            var first = Data(), changed = 0
            for i in 0..<cycles {
                try autoreleasepool {
                    let fresh = try OffscreenRenderer(device: renderer.device, pipelines: pipelines)
                    let pixels = try fresh.renderRGBA8SRGB(packet: packet, width: 768, height: 432)
                    guard pixels.count == stock.count else { throw Failure(reason: "Wrong frame length") }
                    let bytes = Data(pixels)
                    if i == 0 {
                        if triangle {
                            var count = 0, peak = 0
                            for index in stride(from: 0, to: pixels.count, by: 4) {
                                var delta = 0
                                for c in index..<(index + 4) {
                                    delta = max(delta, abs(Int(pixels[c]) - Int(stock[c])))
                                }
                                if delta > 0 { count += 1 }
                                peak = max(peak, delta)
                            }
                            print("triangle vs stock:", count, "pixels differ, peak", peak)
                            if count > 0 { failures += 1 }
                        } else if pixels == stock { throw Failure(reason: "No diagnostic effect for \(name)") }
                        first = bytes
                        try first.write(to: output.appendingPathComponent(name))
                    } else if first != bytes {
                        changed += 1
                        try bytes.write(to: output.appendingPathComponent("\(name)-\(i)"))
                    }
                }
            }
            print(name, cycles, "renders,", changed, "mismatches")
            failures += changed
        }
        if failures > 0 { exit(1) }
    }
}
