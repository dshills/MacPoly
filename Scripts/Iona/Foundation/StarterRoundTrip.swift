// Run beside the local CharacterStudio resources. The destination must be disposable.
import Foundation
import PolyCore
@testable import PolyStorage

let all = StudioStarter.featured
precondition(all.map(\.rawValue) == ["kenji", "evan", "amara", "priya"])
let args = CommandLine.arguments
let folder = URL(fileURLWithPath: args[1], isDirectory: true)
let reader = PackageReader()
for starter in all where args.count == 2 || args.dropFirst(2).contains(starter.rawValue) {
    let source = try reader.read(at: starter.project!)
    let copy = try PackageReader.portraitCopy(of: source, starter: starter, name: nil)
    let renamed = try PackageReader.portraitCopy(of: source, starter: starter, name: "Study")
    precondition(copy.documentID != source.snapshot.documentID && renamed.documentID != copy.documentID)
    precondition(copy.generation == 0 && copy.revision == 0 && renamed.name == "Study")
    let digest = source.snapshot.semanticHash()
    let contact = digest == starter.contactFingerprint || digest == starter.detailFingerprint
    precondition(contact || digest == starter.fingerprint)
    let shapes = copy.objects[copy.objectOrder.first!]!.kind.meshData!.shapeKeys
    precondition(shapes.count == (contact ? 66 : 57))
    if contact {
        let expected = shapes.first { $0.name == "Lid contact" }!.id.rawValue
        precondition(copy.propertyAnimation!.drivers.contains {
            $0.target.channel == .shapeWeight && $0.target.element == expected
        })
    }
    precondition(copy.clips[copy.renderSettings.activeClipID!]!.tracks.count == 14)
    do {
        _ = try PackageReader.portraitCopy(of: source, starter: starter == .kenji ? .amara : .kenji, name: nil)
        fatalError("Accepted the wrong character")
    } catch PolyCoreError.invalidOperation { }
    let url = folder.appendingPathComponent(starter.title + ".macpoly")
    precondition(!FileManager.default.fileExists(atPath: url.path))
    _ = try PackageWriter().write(snapshot: copy, to: url)
    let saved = try reader.read(at: url)
    precondition(!saved.requiresRepair && !saved.snapshot.isReadOnly)
    precondition(saved.snapshot.documentID == copy.documentID && saved.snapshot.semanticHash() == digest)
    print("PASS", starter.title, "identity, rename, refusal, save and reopen", digest)
}
