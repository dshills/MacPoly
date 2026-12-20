// Strict primary-visibility regression using an independently completed EXR.
// Arguments: Drift.macpoly reference-directory [Distance|Aurora] [frame] [count]
import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage

let args = CommandLine.arguments
let file = URL(fileURLWithPath: args[1])
let reference = URL(fileURLWithPath: args[2], isDirectory: true)
let shot = args.count > 3 ? args[3] : "Distance"
let frame = args.count > 4 ? Int(args[4]) ?? -1 : 45
let count = args.count > 5 ? Int(args[5]) ?? 0 : 4
guard ["Distance","Aurora"].contains(shot), (0..<48).contains(frame), (1...512).contains(count) else {
    throw PolyCoreError.invalidOperation("Expected Drift shot, frame 0...47 and 1...512 repeats.")
}
let url = reference.appendingPathComponent(String(format: "%@-%04d.exr", shot, frame))
let expected = try EXRFilmReader.read(from: url)
guard expected.width == 800, expected.height == 500 else {
    throw PolyCoreError.invalidOperation("Use the original 800 × 500 Drift film.")
}
var snapshot = try PackageReader().read(at: file).snapshot
let id = shot == "Distance" ? "65f1bcba-6625-4ccb-b8ad-b6678744e104" : "03edb1ba-909b-4a46-a6f3-e6afd3dd5d93"
snapshot.sceneLayout?.activeSceneID = SceneID(uuidString: id)!
let evaluator = SceneEvaluator()
let packet = evaluator.evaluate(snapshot: snapshot, clipID: snapshot.renderSettings.activeClipID,
    frame: frame, quality: .full, cameraObjectID: snapshot.renderSettings.activeCameraID, aspectRatio: 1.6)
let settings = PathTracerSettings(samplesPerPixel: 24, maxBounces: 4, enableDenoiser: false, enableAOVExport: true)
let plan = PathTraceTilePlan(width: 800, height: 500, transparentBackground: true)
let tracer = try MetalPathTracer()
let mattes = FilmMatteManifest(packet: packet)
var retries = 0
for iteration in 0..<count {
    let metrics = try autoreleasepool {
        try tracer.renderTiles(packet: packet, settings: settings, plan: plan, consume: { tile in
            let film = tile.film(mattes: mattes)
            guard Set(film.channels.keys) == Set(expected.channels.keys) else {
                throw PolyCoreError.invalidOperation("Output channel names changed.")
            }
            for (name, plane) in film.channels {
                func matches<T>(_ values: [T], _ baseline: [T]) -> Bool {
                    values.withUnsafeBytes { bytes in
                        baseline.withUnsafeBytes { source in
                            let stride = MemoryLayout<T>.stride, rowBytes = stride * tile.width
                            for row in 0..<tile.height {
                                let offset = stride * ((tile.y + row) * expected.width + tile.x)
                                if memcmp(bytes.baseAddress! + row * rowBytes, source.baseAddress! + offset, rowBytes) != 0 {
                                    return false
                                }
                            }
                            return true
                        }
                    }
                }
                let same: Bool
                switch (plane, expected.channels[name]) {
                case (.float(let a), .float(let b)): same = matches(a,b)
                case (.half(let a), .half(let b)): same = matches(a,b)
                case (.uint(let a), .uint(let b)): same = matches(a,b)
                default: same = false
                }
                if !same {
                    throw PolyCoreError.invalidOperation("Iteration \(iteration), tile (\(tile.x),\(tile.y)) changed channel \(name).")
                }
            }
        })
    }
    retries += metrics.retriedTiles
}
print("\(shot) \(frame): \(count) renders matched \(expected.channels.count) planes bit for bit. Replayed tiles: \(retries).")
