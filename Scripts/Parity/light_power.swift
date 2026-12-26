import Foundation
import PolyCore
import PolyStorage
import PolyEvaluation

let scene = try PackageReader().read(at:URL(fileURLWithPath:CommandLine.arguments[1])).snapshot
let lamps = scene.objects.values.filter { $0.kind.lightData != nil }
var samples = [String:[Double]]()
for i in 0...192 {
    let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:scene,clipID:scene.renderSettings.activeClipID,
        tick:TimeClock.secondsToTicks((1 + Double(i)/8)/24))
    guard !result.hasErrors else { throw CocoaError(.fileReadCorruptFile) }
    for obj in lamps {
        guard let power = result.pose.lightIntensities[obj.id] else { throw CocoaError(.fileReadCorruptFile) }
        samples[obj.name,default:[]].append(power)
    }
}
print(String(decoding:try JSONEncoder().encode(samples),as:UTF8.self))
