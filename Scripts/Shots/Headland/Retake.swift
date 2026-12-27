// Retake just the long hair in an existing Saltwind package. All unrelated resource IDs stay intact.
let baseline = try PackageReader().read(at: URL(fileURLWithPath: CommandLine.arguments[1])).snapshot
var doc = baseline
guard let cid = doc.renderSettings.activeClipID, let cam = doc.renderSettings.activeCameraID,
    let clip = doc.clips[cid], clip.name == "Saltwind", clip.startFrame == 0, clip.endFrame == end, clip.fps == fps,
    doc.skeletons.count == 1, let rig = doc.skeletons.values.first,
    let hairID = doc.objects.values.first(where: { $0.name.hasPrefix("Seaward   /   ") })?.id,
    doc.meshCaches[hairID] != nil
else { throw PolyCoreError.invalidOperation("Expected the original Saltwind shot.") }
let human = try HumanBones(rig)
let bind = rig.restWorldMatrices()
