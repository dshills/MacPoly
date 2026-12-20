import Foundation
import PolyCore
import PolyStorage

@main
struct ProjectSettingsProbe {
    static func describe(_ library: ProjectSettings.Library) -> [String:Any] {
        ["name":library.name,"folder":library.folder,"enabled":library.enabled,
         "relative":library.relativeLinks,"method":library.method.rawValue.uppercased()]
    }

    static func main() throws {
        let work = URL(fileURLWithPath:FileManager.default.currentDirectoryPath,isDirectory:true)
        let root = work.appending(path:"Origin")
        let assets = root.appending(path:"Assets")
        try FileManager.default.createDirectory(at:assets,withIntermediateDirectories:true)
        let created = try ProjectFile.create(ProjectSettings(name:"Harbor"),at:root.appending(path:"Harbor.macproject"))
        var draft = created.settings
        draft.libraries.append(.init(name:"Rigs",folder:try created.reference(for:assets)))
        let defaults = describe(draft.libraries[0])
        draft.libraries[0].enabled = false
        draft.libraries[0].relativeLinks = false
        draft.libraries[0].method = .link
        _ = try created.saving(draft)
        let edited = describe(draft.libraries[0])
        let moved = work.appending(path:"Relocated")
        try FileManager.default.moveItem(at:root,to:moved)
        let reopened = try ProjectFile.open(moved.appending(path:"Harbor.macproject"))
        guard reopened.settings == draft, reopened.root.path == moved.path else {
            throw LibraryError("Settings or root mismatch.")
        }
        let source = moved.appending(path:"Assets/Rig.macpoly")
        _ = try PackageWriter().write(snapshot:.makeDefault(),to:source)
        draft.libraries[0].enabled = true
        draft.libraries[0].relativeLinks = true
        let active = try reopened.saving(draft)
        let id = draft.libraries[0].id
        let packages = try active.packages(in:id)
        guard packages == ["Rig.macpoly"] else { throw LibraryError("Relocated asset missing.") }
        let shot = moved.appending(path:"Shot.macpoly")
        let initial = DocumentSnapshot.makeEmpty()
        _ = try PackageWriter().write(snapshot:initial,to:shot)
        let plan = try ProjectAssetReview(project:active,libraryID:id,package:packages[0],
                                          destination:initial,shotURL:shot)
        let snapshot = try DocumentReducer.apply(command:plan.command(active:active,shotURL:shot),
                                                 to:initial,selection:.init()).get().snapshot
        _ = try PackageWriter().write(snapshot:snapshot,to:shot)
        guard let link = try LibraryArchive.read(shot).libraryLinks.first,
              try LibraryArchive.locate(link,relativeTo:shot).path == source.path,
              link.sourceID == plan.item.assets.documentID else { throw LibraryError("Missing relocated link.") }
        let output: [String:Any] = [
            "name":reopened.settings.name,"root":reopened.root.lastPathComponent,
            "defaults":defaults,"edited":edited,
            "reopened":describe(reopened.settings.libraries[0]),"resolvedLinkAfterEnabling":link.path,
            "methods":ProjectSettings.Method.allCases.map { $0.rawValue.uppercased() }.sorted()
        ]
        let data = try JSONSerialization.data(withJSONObject:output,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes])
        try data.write(to:work.appending(path:"native.json"),options:.withoutOverwriting)
    }
}
