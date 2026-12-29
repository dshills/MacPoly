// Retake just the long hair in an existing Saltwind package. All unrelated resource IDs stay intact.
let baseline = try PackageReader().read(at: URL(fileURLWithPath: CommandLine.arguments[1])).snapshot
var doc = baseline
guard let cid = doc.renderSettings.activeClipID, let cam = doc.renderSettings.activeCameraID,
    let clip = doc.clips[cid], clip.name == "Saltwind", clip.startFrame == 0, clip.endFrame == end, clip.fps == fps,
    doc.skeletons.count == 1, let rig = doc.skeletons.values.first,
    let bodyID = doc.objects.values.first(where: { $0.name == "Iona" })?.id,
    let cap = doc.hair(on: bodyID).first,
    let cached = doc.objects.values.first(where: { $0.name.hasPrefix("Seaward   /   ") })?.id,
    doc.meshCaches[cached] != nil
else { throw PolyCoreError.invalidOperation("Expected the original Saltwind shot.") }
let human = try HumanBones(rig)
let bind = rig.restWorldMatrices()

let recipe = URL(fileURLWithPath: CommandLine.arguments[2])
var hero = try StudioCharacter.read(Data(contentsOf: recipe))
let removed = [cap, cached]
doc = try DocumentReducer.apply(command: .deleteObjects(objectIDs: removed, keepChildren: true),
                                to: doc, selection: .init()).get().snapshot
for id in removed {
    guard let mesh = baseline.objects[id]?.kind.meshData?.meshID,
        !doc.objects.values.contains(where: { $0.kind.meshData?.meshID == mesh }) else { continue }
    doc.meshes[mesh] = nil
    doc.meshNames[mesh] = nil
}
