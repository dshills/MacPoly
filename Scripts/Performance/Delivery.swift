import Foundation
import CryptoKit
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyJobs

// Duplicate the original File menu sequence for the baseline. Both sides
// include preflight, conversion, writes and manifest, excluding user prompts.
let files = FileManager.default
let base = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try files.createDirectory(at: base, withIntermediateDirectories: false)
defer { try? files.removeItem(at: base) }
var scene = DocumentSnapshot.makeDefault(name: "Asset")
let id = scene.meshes.keys.first!
scene.meshes[id] = .sinusoidGrid(id: id, quadsX: 100, quadsZ: 50,
    sizeX: 20, sizeZ: 10, amplitude: 0.15, seed: 421)

@MainActor func deliver(_ destination: URL, interrupt: Bool) throws -> URL {
    #if BASELINE
    let glb = GLBExporter.preflightGLBExport(snapshot: scene)
    let usd = USDExporter.preflightUSDExport(snapshot: scene)
    let obj = OBJExchange.preflightOBJExport(snapshot: scene)
    let evaluator = SceneEvaluator()
    var manifest = ["schema":"com.macpoly.delivery-manifest/1.0", "assetName":"Asset"]
    let url = destination.appendingPathComponent("Asset.glb")
    _ = try GLBExporter.exportGLB(snapshot: scene, to: url, options: .init(
        approvedLosses: glb.requiredLossCodes, evaluator: evaluator))
    let glbData = try Data(contentsOf: url)
    let usdData = try USDExporter.exportUSDZ(snapshot: scene, options: .init(
        approvedLosses: usd.requiredLossCodes, evaluator: evaluator)).0
    try usdData.write(to: destination.appendingPathComponent("Asset.usdz"), options: .atomic)
    if interrupt { throw CancellationError() }
    let objURL = destination.appendingPathComponent("Asset.obj")
    _ = try OBJExchange.exportOBJ(snapshot: scene, to: objURL, options: .init(
        approvedLosses: obj.requiredLossCodes, evaluator: evaluator))
    for (key, data) in [("glb",glbData),("usdz",usdData),("obj",try Data(contentsOf: objURL))] {
        manifest[key+"SHA256"] = SHA256.hash(data: data).map { String(format:"%02x",$0) }.joined()
    }
    try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted,.sortedKeys])
        .write(to: destination.appendingPathComponent("Asset-delivery.json"), options: .atomic)
    return destination
    #else
    let review = try AssetDelivery.Review(snapshot: scene)
    return try AssetDelivery.publish(snapshot: scene, approved: review, in: destination) {
        if interrupt && $0 == .obj { throw CancellationError() }
    }
    #endif
}

var times = [Double]()
for trial in -1...5 {
    let folder = base.appendingPathComponent(String(trial))
    try files.createDirectory(at: folder, withIntermediateDirectories: false)
    do {
        let start = DispatchTime.now().uptimeNanoseconds
        let output = try deliver(folder, interrupt: trial == -1)
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start)/1e6
        let names = try files.contentsOfDirectory(atPath: output.path)
        precondition(trial >= 0 && names.count == 4)
        if trial > 0 { times.append(ms) }
    } catch is CancellationError {
        let count = try files.contentsOfDirectory(atPath: folder.path).count
        precondition(trial == -1)
        print("Partial entries after interruption:", count)
        #if !BASELINE
        precondition(count == 0)
        #endif
    }
}
print("Delivery median ms", times.sorted()[2])
