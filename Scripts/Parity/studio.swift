// Link the migrated projector, preserve an independent finish through a remote
// control change and prepare a two-shot job that travels without the library.
import Foundation
import PolyCore
import PolyStorage
import PolyJobs
import simd

@main enum StudioMigration {
    static func main() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let source = root.appending(path:"Matinee.macpoly")
        let update = root.appending(path:"Revised.macpoly")
        let offline = root.appending(path:"Batch",directoryHint:.isDirectory)
        try FileManager.default.createDirectory(at:offline,withIntermediateDirectories:false)
        let history = TransactionHistory(initialSnapshot:DocumentSnapshot.makeEmpty(name:"Late show"))
        func commit(_ command:DocumentCommand) throws {
            switch history.commit(command:command) {
            case .committed: break
            case .requiresConfirmation(let warning): throw LibraryError(warning.message)
            case .failed(let error): throw error
            }
        }
        let first = try LibraryReview(url:source,mode:.link,destination:history.committedSnapshot)
        try commit(first.command())
        let linked = history.committedSnapshot
        guard let link = linked.libraryLinks.first,
              let component = first.assets.objects.values.first(where:{ $0.name == "Power" }),
              let paint = first.assets.materials.values.first(where:{ $0.name == "Enamel" }),
              let camera = first.assets.renderSettings.activeCameraID,
              let clip = first.assets.renderSettings.activeClipID,
              var local = linked.materials[link.localID(paint.id)] else { throw LibraryError("Incomplete migration.") }
        let key = link.localID(component.id)
        local.baseColorFactor = [0.535,0.067,0.029,1]
        try commit(.updateMaterial(material:local))
        try commit(.renameObject(objectID:key,newName:"Switch"))
        let before = history.committedSnapshot
        let review = try LibraryReview(url:update,mode:.resync(link.id),destination:before)
        try commit(review.command())
        let after = history.committedSnapshot
        guard after.objects[key]?.name == "Switch",
              after.objects[key]?.transform != before.objects[key]?.transform,
              after.objects[key]?.transform == review.assets.objects[component.id]?.transform,
              after.materials[local.id] == local, history.undoCount == 4 else {
            throw LibraryError("The override or remote change did not survive resync.")
        }
        _ = try history.undo().get()
        guard history.committedSnapshot.semanticHash() == before.semanticHash() else { throw LibraryError("Undo mismatch.") }
        _ = try history.redo().get()
        guard history.committedSnapshot.semanticHash() == after.semanticHash() else { throw LibraryError("Redo mismatch.") }
        var shot = history.committedSnapshot
        shot.environment = first.assets.environment
        shot.calibratedLighting = true
        shot.renderSettings = .init(width:1600,height:1100,activeCameraID:link.localID(camera),activeClipID:link.localID(clip))
        let close = SceneObject(name:"Close",collectionID:shot.rootCollectionID,
            transform:CameraMath.cameraWorldTransform(eye:[2.35,2.6,4.67],target:[0.26,1.25,0]),
            kind:.camera(.init(projection:.perspective(focalLengthMM:60))))
        shot = try DocumentReducer.apply(command:.addObject(object:close),to:shot,selection:.init()).get().snapshot
        let url = offline.appending(path:"LateShow.macpoly")
        let packed = try LibraryArchive.pack(shot,to:url)
        guard packed.libraryLinks.first?.packed == true, packed.objects[key]?.name == "Switch",
              packed.materials[local.id] == local else { throw LibraryError("The offline copy lost edits.") }
        let plans = [DeliveryShot(name:"Close",start:6,end:17,clip:link.localID(clip),camera:close.id,movie:.mp4H264),
                     DeliveryShot(name:"Wide",start:24,end:47,clip:link.localID(clip),camera:link.localID(camera),movie:.mp4H264)]
        let job = DeliveryPlan(package:"LateShow.macpoly",generation:"Screening",width:800,height:550,
                               shots:plans,rate:try RationalRate(24),samples:4)
        try JSONEncoder().encode(job).write(to:offline.appending(path:"job.json"))
        print("Synced",link.generation,review.plan.sourceGeneration,"objects",packed.objectOrder.count,"commands",history.undoCount)
    }
}
