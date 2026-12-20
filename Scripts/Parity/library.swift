import Foundation
import PolyCore
import PolyStorage
import simd

func require(_ condition: Bool, _ message: String) throws {
    guard condition else { throw LibraryError(message) }
}

func applying(_ command: DocumentCommand, to shot: DocumentSnapshot) throws -> DocumentSnapshot {
    try DocumentReducer.apply(command:command,to:shot,selection:.init()).get().snapshot
}

func fixture() throws -> DocumentSnapshot {
    var result = DocumentSnapshot.makeEmpty(name:"Lighthouse rig")
    let rig = SkeletonResource.makeTwoBoneRig(name:"Beacon")
    result.skeletons[rig.id] = rig
    let mesh = MeshHandle.cube()
    let skin = MeshSkinBinding.computeAutomaticWeights(mesh:mesh,meshWorldMatrix:matrix_identity_double4x4,skeleton:rig)
    let png = try MeshHandle.encodeRGBA8ToPNG(rgba8:Data([30,65,90,255]),width:1,height:1).get()
    let image = ImageResource(name:"Blue",format:.png,width:1,height:1,encodedBytes:png)
    result.images[image.id] = image
    var material = MaterialResource(name:"Frame",metallicFactor:0.1,roughnessFactor:0.35)
    material.baseColorTexture = .init(imageID:image.id)
    result.materials[material.id] = material
    let data = MeshObjectData(meshID:mesh.meshID,materialSlots:[material.id],skinBinding:skin)
    let object = SceneObject(name:"Mast",collectionID:result.rootCollectionID,kind:.mesh(data))
    result = try applying(.addObject(object:object,mesh:mesh,meshName:"Frame"),to:result)
    let joint = rig.joints[1].id
    let motion = AnimationTrack(target:.jointRotation(rig.id,joint),keyframes:[
        .init(tick:0,value:.quat(.identity)),
        .init(tick:TimeClock.frameToTicks(frame:12,fps:24),value:.quat(Quatd(axis:[0,0,1],angleDegrees:17)))])
    let clip = AnimationClip(name:"Flex",tracks:[motion])
    result.clips[clip.id] = clip
    return result
}

func verifyShot(_ shot: DocumentSnapshot) throws {
    try shot.validateLibraryClosure()
    guard let mesh = shot.objects.values.first?.kind.meshData, let skin = mesh.skinBinding,
          !skin.vertexWeights.isEmpty, let skeleton = shot.skeletons[skin.skeletonID],
          case let .jointRotation(rig,joint)? = shot.clips.values.first?.tracks.first?.target,
          skeleton.id == rig, skeleton.joints[1].id == joint,
          let materialID = mesh.materialSlots.compactMap({ $0 }).first, let material = shot.materials[materialID],
          let imageID = material.baseColorTexture?.imageID, shot.images[imageID]?.encodedBytes.isEmpty == false else {
        throw LibraryError("Incomplete rig, skin, action, material or image dependency.")
    }
}

func verifyOffline(_ folder: URL) throws {
    for (name,roughness) in [("Shot-A",0.87),("Shot-B",0.54)] {
        let shot = try LibraryArchive.verify(at:folder.appending(path:name))
        try verifyShot(shot)
        try require(shot.materials.values.first?.roughnessFactor == roughness,"Lost local or upstream choice.")
        try require(shot.materials.values.first?.metallicFactor == 0.6,"Missed independent upstream edit.")
    }
    let appended = try LibraryArchive.read(folder.appending(path:"Shot-C.macpoly"))
    try verifyShot(appended)
    try require(appended.libraryLinks.isEmpty && appended.materials.values.first?.roughnessFactor == 0.35,
                "Appended shot changed.")
}

func run() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    if args.count == 2, args.first == "--verify" {
        try verifyOffline(URL(fileURLWithPath:args[1]))
        print("Offline verification passed")
        return
    }
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(path:UUID().uuidString)
    try fm.createDirectory(at:root,withIntermediateDirectories:false)
    defer { try? fm.removeItem(at:root) }
    let upstream = root.appending(path:"Library.macpoly")
    let archive = root.appending(path:"Packages")
    try fm.createDirectory(at:archive,withIntermediateDirectories:false)
    _ = try PackageWriter().write(snapshot:fixture(),to:upstream)
    var source = try LibraryArchive.read(upstream)
    let sourceMaterial = source.materials.keys.first!
    let destination = DocumentSnapshot.makeEmpty(name:"Shot")
    let a = try LibraryReview(url:upstream,mode:.link,destination:destination)
    var first = try applying(a.command(),to:destination)
    let b = DocumentSnapshot.makeEmpty(name:"Second")
    var second = try applying(LibraryReview(url:upstream,mode:.link,destination:b).command(),to:b)
    let c = DocumentSnapshot.makeEmpty(name:"Third")
    let third = try applying(LibraryReview(url:upstream,mode:.append,destination:c).command(),to:c)
    _ = try LibraryArchive.pack(third,to:archive.appending(path:"Shot-C.macpoly"))
    let local = first.libraryLinks[0].localID(sourceMaterial)
    var material = first.materials[local]!
    material.roughnessFactor = 0.87
    first = try applying(.updateMaterial(material:material),to:first)
    let before = root.appending(path:"First.macpoly")
    _ = try PackageWriter().write(snapshot:first,to:before)
    first = try LibraryArchive.read(before)
    source.materials[sourceMaterial]?.roughnessFactor = 0.54
    source.materials[sourceMaterial]?.metallicFactor = 0.6
    _ = try PackageWriter().write(snapshot:source,to:upstream)
    let review = try LibraryReview(url:upstream,mode:.resync(first.libraryLinks[0].id),destination:first)
    try require(review.plan.conflicts.count == 1 && review.plan.conflicts[0].field == "roughnessFactor",
                "Expected one roughness conflict, got \(review.plan.conflicts.map(\.field)).")
    try require((try? review.command()) == nil,"Silently accepted a conflict.")
    first = try applying(review.command(resolutions:[review.plan.conflicts[0].id:.local]),to:first)
    second = try applying(LibraryReview(url:upstream,mode:.resync(second.libraryLinks[0].id),destination:second).command(),to:second)
    try require(first.materials[local] != nil,"Material identity changed.")
    for (name,shot) in [("Shot-A",first),("Shot-B",second)] {
        try verifyShot(shot)
        try LibraryArchive.archive(shot,sources:[shot.libraryLinks[0].id:upstream],to:archive.appending(path:name))
    }
    try fm.moveItem(at:upstream,to:root.appending(path:"Disconnected"))
    let offline = args.first.map { URL(fileURLWithPath:$0) } ?? root.appending(path:"Moved")
    try fm.moveItem(at:archive,to:offline)
    try verifyOffline(offline)
    let unpacked = try LibraryArchive.unpack(at:offline.appending(path:"Shot-A"),to:offline.appending(path:"Editable.macpoly"))
    try require(!unpacked.libraryLinks[0].packed && !unpacked.libraryLinks[0].path.hasPrefix("/"),"Unpack did not restore relative links.")
    try verifyShot(unpacked)
    print("{\"linkedShots\":2,\"appendedShots\":1,\"resolvedConflicts\":1,\"verifiedOffline\":true,\"verifiedUnpack\":true}")
}

do { try run() } catch {
    FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8))
    exit(1)
}
