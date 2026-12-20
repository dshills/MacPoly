import Foundation
import PolyCore
import PolyStorage
import XCTest

final class LibraryDependencyTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        addTeardownBlock { try FileManager.default.removeItem(at:root) }
        return root
    }

    private func image(_ red: UInt8) throws -> PolyCore.ImageResource {
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8:Data([red,7,33,255]),width:1,height:1,
                                                 isSRGB:true,preserveAlpha:true).get()
        return .init(name:"Tile \(red)",format:.png,width:1,height:1,encodedBytes:png)
    }

    private func applied(_ command: DocumentCommand, to shot: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command:command,to:shot,selection:.init()).get().snapshot
    }

    func testActionChannelAndHandlesFollowRemappedPropertyCurves() throws {
        var source = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(source.defaultInitialSelection.activeObjectID)
        let clip = AnimationClip(name:"Curve"), track = TrackID()
        let key = Keyframe(tick:0,value:.scalar(1))
        let channel = ActionChannel(trackID:track,group:"Primary",handles:[.init(keyID:key.id,incoming:0.25,outgoing:0.5)],
                                    modifiers:[.affine(scale:2,offset:3)])
        source.clips[clip.id] = clip
        let custom = CustomProperty(objectID:id,key:"Travel",value:0.5)
        source.propertyAnimation = .init(
            curves:[.init(id:track,clipID:clip.id,target:.init(id.rawValue,.locationY),keys:[key],channel:channel)],
            drivers:[.init(target:.init(id.rawValue,.locationX),expression:"span + 1",variables:["span":custom.path])],
            custom:[custom]
        )
        try source.validateLibraryClosure()
        let root = try folder()
        var shot = DocumentSnapshot.makeEmpty()
        for (index,mode) in [LibraryImport.link,.append,.appendReuse,.appendReuse].enumerated() {
            let plan = try LibraryService.prepare(mode,source:source,path:"Moving.macpoly",destination:shot)
            shot = try applied(plan.command(),to:shot)
            let curves = try XCTUnwrap(shot.propertyAnimation?.curves)
            XCTAssertEqual(curves.count,index+1)
            XCTAssertEqual(Set(curves.map(\.id)).count,curves.count)
            XCTAssertEqual(Set(curves.map(\.clipID)),Set(shot.clips.keys))
            XCTAssertEqual(Set(curves.map(\.target.owner)).count,curves.count)
            for curve in curves {
                XCTAssertNotEqual(curve.id,track)
                XCTAssertEqual(curve.channel?.trackID,curve.id)
                XCTAssertEqual(curve.channel?.handles,channel.handles)
                XCTAssertEqual(curve.channel?.modifiers,channel.modifiers)
                XCTAssertNotNil(shot.objects[ObjectID(curve.target.owner)])
            }
        }
        let path = root.appending(path:"Moving.macpoly")
        _ = try PackageWriter().write(snapshot:shot,to:path)
        let reopened = try LibraryArchive.read(path)
        XCTAssertEqual(reopened.propertyAnimation,shot.propertyAnimation)
        let link = try XCTUnwrap(reopened.libraryLinks.first)
        let update = try LibraryService.prepare(.resync(link.id),source:source,path:link.path,destination:reopened)
        let resynced = try applied(update.command(),to:reopened)
        XCTAssertEqual(resynced.propertyAnimation,shot.propertyAnimation)
        XCTAssertEqual(resynced.semanticHash(),reopened.semanticHash())
        source.propertyAnimation?.custom[0].value = 1.5
        let revised = try LibraryService.prepare(.resync(link.id),source:source,path:link.path,destination:reopened)
        let edited = try applied(revised.command(),to:reopened)
        XCTAssertEqual(edited.propertyAnimation?.custom.map(\.value),[1.5,0.5,0.5,0.5])
        XCTAssertEqual(edited.propertyAnimation?.drivers,reopened.propertyAnimation?.drivers)
        XCTAssertEqual(edited.propertyAnimation?.curves,reopened.propertyAnimation?.curves)
    }

    func testCannotRemoveLinkedImageStillUsedByShotEnvironment() throws {
        var source = DocumentSnapshot.makeEmpty()
        let sky = try image(83)
        source.images[sky.id] = sky
        let empty = DocumentSnapshot.makeEmpty()
        let first = try LibraryService.prepare(.link,source:source,path:"Sky.macpoly",destination:empty)
        var shot = try applied(first.command(),to:empty)
        let link = try XCTUnwrap(shot.libraryLinks.first)
        let local = link.localID(sky.id)
        shot.environment.hdriImageID = local
        source.images.removeAll()
        func review(_ choice: [String:LibraryResolution]) throws -> DocumentSnapshot {
            let plan = try LibraryService.prepare(.resync(link.id),source:source,path:link.path,
                                                  destination:shot,resolutions:choice)
            return try applied(plan.command(),to:shot)
        }
        let plan = try LibraryService.prepare(.resync(link.id),source:source,path:link.path,destination:shot)
        let conflict = try XCTUnwrap(plan.conflicts.first { $0.kind == .image })
        XCTAssertThrowsError(try review([conflict.id:.upstream]))
        let retained = try review([conflict.id:.local])
        XCTAssertEqual(retained.images[local]?.encodedBytes,sky.encodedBytes)
        XCTAssertEqual(retained.environment.hdriImageID,local)
        shot.environment.hdriImageID = nil
        XCTAssertNil(try review([conflict.id:.upstream]).images[local])
    }

    private func tiledAsset() throws -> DocumentSnapshot {
        var asset = DocumentSnapshot.makeDefault()
        let base = try XCTUnwrap(asset.meshes.values.first)
        let mesh = try base.addingUVLayer(name:"Secondary").addingColorLayer(name:"Paint")
        asset.meshes[base.meshID] = mesh
        let uv = try XCTUnwrap(mesh.uvLayers.first { $0.name == "Secondary" })
        let a = try image(12), b = try image(60)
        asset.images = [a.id:a,b.id:b]
        let binding = TextureBinding(imageID:a.id,uvLayerID:uv.id,udimTiles:[1001:a.id,1002:b.id])
        var material = try XCTUnwrap(asset.materials.values.first)
        material.baseColorTexture = binding
        var graph = MaterialPreset.metal.graph()
        graph.program?.nodes[0] = .init("base",.imageColor,inputs:["vector":"uv"],texture:binding)
        material.shaderGraph = graph
        asset.materials[material.id] = material
        try asset.validateLibraryClosure()
        return asset
    }

    func testTextureGraphTilesAndIndependentCopiesThroughLinkReuseAndPack() throws {
        let root = try folder()
        let project = try tiledAsset()
        var copy = project
        copy.documentID = DocumentID()
        let one = root.appending(path:"A.macpoly"), two = root.appending(path:"B.macpoly")
        _ = try PackageWriter().write(snapshot:project,to:one)
        _ = try PackageWriter().write(snapshot:copy,to:two)
        var shot = DocumentSnapshot.makeEmpty()
        var sources = [UUID:URL]()
        for (url,mode) in [(one,LibraryImport.link),(two,.link),(one,.appendReuse),(one,.appendReuse),(two,.appendReuse)] {
            let review = try LibraryReview(url:url,mode:mode,destination:shot)
            if let link = review.plan.linkID { sources[link] = url }
            shot = try applied(review.command(),to:shot)
        }
        func check(_ doc: DocumentSnapshot) throws {
            XCTAssertEqual(doc.objects.count,5*project.objects.count)
            XCTAssertEqual(doc.meshes.count,4)
            XCTAssertEqual(doc.materials.count,4)
            XCTAssertEqual(doc.images.count,8)
            XCTAssertTrue(Set(doc.images.keys).isDisjoint(with:project.images.keys))
            var owners = Set<ImageID>()
            for material in doc.materials.values {
                let texture = try XCTUnwrap(material.baseColorTexture)
                XCTAssertEqual(texture,material.shaderGraph?.program?.textures.first)
                XCTAssertEqual(texture.udimTiles?[1001],texture.imageID)
                XCTAssertEqual(doc.images[texture.imageID]?.name,"Tile 12")
                let tile = try XCTUnwrap(texture.udimTiles?[1002])
                XCTAssertEqual(doc.images[tile]?.name,"Tile 60")
                XCTAssertTrue(owners.insert(tile).inserted)
                XCTAssertTrue(owners.insert(texture.imageID).inserted)
                let user = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData?.materialSlots.contains(material.id) == true })
                let id = try XCTUnwrap(user.kind.meshData?.meshID)
                let resource = try XCTUnwrap(doc.meshes[id])
                XCTAssertEqual(resource.meshID,id)
                XCTAssertEqual(resource.uvLayers.first { $0.name == "Secondary" }?.id,texture.uvLayerID)
                XCTAssertEqual(resource.colorLayers.first?.name,"Paint")
            }
            try doc.validateLibraryClosure()
        }
        try check(shot)
        let archive = root.appending(path:"Archive")
        try LibraryArchive.archive(shot,sources:sources,to:archive)
        let packed = try LibraryArchive.verify(at:archive)
        try check(packed)
        let unpacked = try LibraryArchive.unpack(at:archive,to:root.appending(path:"Editable.macpoly"))
        try check(unpacked)
        let repeatAppend = try LibraryReview(url:one,mode:.appendReuse,destination:unpacked)
        XCTAssertEqual(repeatAppend.plan.changes.reused,4)
    }
}
