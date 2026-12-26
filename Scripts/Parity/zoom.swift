import Foundation
import PolyCore
import PolyStorage
import PolyEvaluation

let scene = try PackageReader().read(at:URL(fileURLWithPath:CommandLine.arguments[1])).snapshot
let cameras = scene.objects.values.filter { $0.kind.cameraData != nil }
guard cameras.count == 4, let active = scene.renderSettings.activeCameraID,
      scene.objects[active]?.name == "Wide" else { throw CocoaError(.fileReadCorruptFile) }
var samples = [String:[Double]]()
for i in 0...192 {
    let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:scene,clipID:scene.renderSettings.activeClipID,
        tick:TimeClock.secondsToTicks((1 + Double(i)/8)/24))
    guard !result.hasErrors else { throw CocoaError(.fileReadCorruptFile) }
    for obj in cameras {
        guard let mm = result.pose.cameraFocalLengths[obj.id] else { throw CocoaError(.fileReadCorruptFile) }
        samples[obj.name,default:[]].append(mm)
    }
}
print(String(decoding:try JSONEncoder().encode(samples),as:UTF8.self))
