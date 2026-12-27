import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

guard CommandLine.arguments.count == 3 else {
    throw PolyCoreError.invalidOperation("Expected a groom study and a new output folder.")
}
let source = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let files = FileManager.default
try files.createDirectory(at: output, withIntermediateDirectories: false)
for file in ["CREDIT.md", "Infinite-Scan_License.txt"] {
    try files.copyItem(at: source.appending(path: file), to: output.appending(path: file))
}
let attribution = output.appending(path: "CREDIT.md")
let credit = try String(contentsOf: attribution, encoding: .utf8)
try (credit + "Portrait Studio adds head-relative camera framing, eye focus and two lighting setups.\n")
    .write(to: attribution, atomically: true, encoding: .utf8)
for name in ["Lee", "Mira"] {
    let base = try PackageReader().read(at: source.appending(path: name + ".macpoly")).snapshot
    let head = base.objects.values.first { $0.name.hasPrefix("Infinite") }!.id
    let left = base.objects.values.first { $0.name == "Left iris" }!.id
    let right = base.objects.values.first { $0.name == "Right iris" }!.id
    for view in PortraitView.allCases {
        let history = TransactionHistory(initialSnapshot: base)
        let stem = name + "-" + view.rawValue
        var lens: SceneObject?
        var neutral: DocumentSnapshot?
        for rim in [false, true] {
            let path = output.appending(path: stem + (rim ? "-Rim.macpoly" : "-Neutral.macpoly"))
            let plan = try StudioStageBuilder.portrait(
                for: history.currentSnapshot, subject: head, leftEye: left, rightEye: right,
                view: view, rimLit: rim, muteOtherLights: true
            ) { base, modifiers in
                let result = ModifierStackEvaluator.evaluate(baseMesh: base, modifiers: modifiers, quality: .full)
                guard result.isValid, result.instanceSets.isEmpty else {
                    throw PolyCoreError.invalidOperation(
                        "Apply or fix the head modifiers before framing this portrait.")
                }
                return result.mesh
            }
            if let first = lens { precondition(first == plan.camera && plan.replaced.count == 4) }
            lens = plan.camera
            let result = history.commit(command: plan.command)
            guard result.isCommitted else { fatalError(String(describing: result)) }
            let doc = history.currentSnapshot
            precondition(doc.objects.count == base.objects.count + 4)
            precondition(doc.grooms == base.grooms)
            precondition(doc.objects.values.filter { $0.kind.lightData != nil && $0.renderVisible }.count == 3)
            guard !FileManager.default.fileExists(atPath: path.path) else {
                fatalError("Choose an empty output directory")
            }
            _ = try PackageWriter().write(snapshot: doc, to: path)
            let reopened = try PackageReader().read(at: path).snapshot
            precondition(
                reopened.objects == doc.objects && reopened.renderSettings == doc.renderSettings
                    && reopened.environment == doc.environment)
            if let neutral {
                precondition(
                    reopened.environment == neutral.environment && reopened.renderSettings == neutral.renderSettings
                )
                let changed = doc.objectOrder.filter { neutral.objects[$0] != reopened.objects[$0] }
                precondition(changed == [plan.lights[2].id])
                var rim = reopened.objects[changed[0]]!
                var data = rim.kind.lightData!
                data.intensity = neutral.objects[rim.id]!.kind.lightData!.intensity
                rim.kind = .light(data)
                precondition(rim == neutral.objects[rim.id])
            } else {
                neutral = reopened
            }
            print(stem, rim, plan.distance, doc.objects[plan.focusTarget]!.name)
        }
        _ = try history.undo().get()
        _ = try history.undo().get()
        precondition(history.currentSnapshot.semanticHash() == base.semanticHash())
        _ = try history.redo().get()
        _ = try history.redo().get()
        precondition(history.currentSnapshot.renderSettings.activeCameraID == lens?.id)
    }
}
