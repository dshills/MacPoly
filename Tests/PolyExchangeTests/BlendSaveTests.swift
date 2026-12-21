import Foundation
import PolyCore
import PolyGeometry
@testable import PolyExchange
import XCTest

final class BlendSaveTests: XCTestCase {
    private func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        addTeardownBlock { try? FileManager.default.removeItem(at:dir) }
        return dir
    }

    func testTextBlocksNeverSilentlyLeaveTheDocument() throws {
        var scene = DocumentSnapshot.makeDefault()
        scene.textBlocks = [.init(name:"Notes", language:.python, body:"print('private text')")]
        let report = BlendSave.preflight(snapshot:scene)
        XCTAssertTrue(report.errors.isEmpty)
        XCTAssertTrue(report.losses.contains { $0.contains("Text blocks") })
        let copy = try scratch().appendingPathComponent("Text.blend")
        XCTAssertThrowsError(try BlendSave.write(snapshot:scene,to:copy,acceptLosses:false))
        XCTAssertFalse(FileManager.default.fileExists(atPath:copy.path))
        _ = try BlendSave.write(snapshot:scene,to:copy,acceptLosses:true)
        XCTAssertNil(try Data(contentsOf:copy).range(of:Data("private text".utf8)))
    }

    func testMixedSmoothingAndSharedSharpEdges() throws {
        var scene = DocumentSnapshot.makeDefault()
        let initial = try XCTUnwrap(scene.meshes.values.first)
        let smooth = try initial.setFaceAttributes(faceIDs:[initial.faces[1].id,initial.faces[4].id],smooth:true).get().mesh
        let input = try smooth.setEdgeFlags(edgeIDs:[smooth.edges[1].id,smooth.edges[8].id],setFlags:1).get().mesh
        scene.meshes[input.meshID] = input
        func sharpPairs(_ mesh:MeshHandle) -> Set<[Int]> {
            let lookup = Dictionary(uniqueKeysWithValues:mesh.vertices.enumerated().map { ($0.element.id,$0.offset) })
            return Set(mesh.edges.filter { $0.flags & 1 != 0 }.map { [lookup[$0.v0]!,lookup[$0.v1]!].sorted() })
        }
        let url = try scratch().appendingPathComponent("Shaded.blend")
        _ = try BlendSave.write(snapshot:scene,to:url,acceptLosses:true)
        let restored = try BlendProject(from:url).convert(acceptLosses:true)
        let result = try XCTUnwrap(restored.meshes.values.first)
        XCTAssertEqual(result.faces.map { $0.flags & 1 },input.faces.map { $0.flags & 1 })
        XCTAssertEqual(sharpPairs(result),sharpPairs(input))
        XCTAssertEqual(sharpPairs(result).count,2)
    }

    func testMarkedEdgesAndUVPinsStayAttachedToTheirMaps() throws {
        var doc = DocumentSnapshot.makeDefault()
        let base = try XCTUnwrap(doc.meshes.values.first)
        let pin = UInt32(PG_CORNER_UV_PINNED.rawValue)
        let seam = UInt32(PG_EDGE_SEAM.rawValue), crease = UInt32(PG_EDGE_CREASE.rawValue)
        let first = try base.setEdgeFlags(edgeIDs:[base.edges[0].id,base.edges[3].id],setFlags:seam).get().mesh
        let second = try first.setEdgeFlags(edgeIDs:[base.edges[3].id,base.edges[6].id],setFlags:crease).get().mesh
        let uv = try XCTUnwrap(second.uvCoordinates())
        let pinned = try second.uvSetPins(cornerIDs:[second.corners[0].id],pinned:true).get().mesh
        let added = try pinned.addingUVLayer(name:"Decal",coordinates:uv)
        let decal = try XCTUnwrap(added.uvLayers.first { $0.name == "Decal" })
        let mesh = try added.activatingUVLayer(decal.id).settingRenderUVLayer(0)
            .uvSetPins(cornerIDs:[added.corners[2].id,added.corners[3].id],pinned:true).get().mesh
        doc.meshes[mesh.meshID] = mesh
        let url = try scratch().appendingPathComponent("Marked.blend")
        let report = try BlendSave.write(snapshot:doc,to:url,acceptLosses:true)
        XCTAssertFalse(report.losses.contains { $0.contains("Pins") || $0.contains("seam") || $0.contains("crease") })
        let project = try BlendProject(from:url)
        let out = try XCTUnwrap(project.convert(acceptLosses:true).meshes.values.first)
        func marks(_ m:MeshHandle) -> [[Int]:UInt32] {
            let index = Dictionary(uniqueKeysWithValues:m.vertices.enumerated().map { ($0.element.id,$0.offset) })
            return Dictionary(uniqueKeysWithValues:m.edges.map { ([index[$0.v0]!,index[$0.v1]!].sorted(),$0.flags) })
        }
        XCTAssertEqual(marks(mesh),marks(out))
        XCTAssertEqual(out.uvLayers,mesh.uvLayers)
        XCTAssertEqual(out.corners.indices.filter { out.corners[$0].flags & pin != 0 },[2,3])
        let original = try out.activatingUVLayer(0)
        XCTAssertEqual(original.corners.indices.filter { original.corners[$0].flags & pin != 0 },[0])

        // Fractional weights cannot be represented by the native binary bit.
        let a = project.archive
        let record = try a.record(XCTUnwrap(a.blocks.first { $0.code == "ME" }))
        let attributes = try record.nested("attribute_storage").target("dna_attributes")
        var data = a.data
        for i in 0..<attributes.count {
            let item = try a.record(attributes,i)
            let n = try item.target("name")
            if try a.string(n.start,n.length) == "crease_edge" {
                let d = try a.record(item.target("data")).target("data")
                data.replaceSubrange(d.start..<(d.start+4),with:[0,0,0,63])
            }
        }
        let fractional = try BlendProject(source:url,data:data)
        XCTAssertThrowsError(try fractional.convert(acceptLosses:true)) { error in
            XCTAssertTrue(String(describing:error).contains("fractional"))
        }
    }

    func testFreshSceneExclusiveWriteReadAndEdit() throws {
        let dir = try scratch()
        var scene = DocumentSnapshot.makeDefault(name:"Azul")
        let object = try XCTUnwrap(scene.objectOrder.first)
        let mesh = try XCTUnwrap(scene.objects[object]?.kind.meshData)
        scene.objects[object]?.transform = Transform(translation:[2,3,-4],scale:[1,1.25,1.5])
        let twin = SceneObject(name:"Twin",collectionID:scene.rootCollectionID,parentID:object,kind:.mesh(mesh))
        scene.objects[twin.id] = twin
        scene.objectOrder.append(twin.id)
        let root = scene.rootCollectionID
        scene.collections[root]?.objectIDs.append(twin.id)
        let report = BlendSave.preflight(snapshot:scene)
        XCTAssertTrue(report.errors.isEmpty)
        XCTAssertFalse(report.losses.isEmpty)
        XCTAssertEqual(report.polygons,6)
        XCTAssertEqual(report.meshes,1)
        let url = dir.appendingPathComponent("test.blend")
        XCTAssertThrowsError(try BlendSave.write(snapshot:scene,to:url))
        XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
        _ = try BlendSave.write(snapshot:scene,to:url,acceptLosses:true)
        let first = try Data(contentsOf:url)
        XCTAssertThrowsError(try BlendSave.write(snapshot:scene,to:url,acceptLosses:true))
        let second = dir.appendingPathComponent("other.blend")
        _ = try BlendSave.write(snapshot:scene,to:second,acceptLosses:true)
        XCTAssertEqual(first,try Data(contentsOf:second))
        let project = try BlendProject(from:url)
        XCTAssertEqual(project.inventory.schemaSHA256,BlendLimits.hash(BlendSchema.profile.data))
        XCTAssertEqual(project.inventory.structures["Mesh"],1)
        XCTAssertNil(project.inventory.structures["Text"])
        let changes = BlendChanges(sourceSHA256:project.inventory.sourceSHA256,values:["OBTwin/location.X":3])
        let edited = dir.appendingPathComponent("edited.blend")
        try project.writeCopy(changes,to:edited)
        let loaded = try BlendProject(from:edited).convert(acceptLosses:true)
        let copy = try XCTUnwrap(loaded.objects.values.first { $0.name == "Twin" })
        let parent = try XCTUnwrap(copy.parentID.flatMap { loaded.objects[$0] })
        XCTAssertEqual(copy.transform.translation,[3,0,0])
        XCTAssertEqual(parent.transform.translation,[2,3,-4])
        XCTAssertEqual(parent.transform.scale,[1,1.25,1.5])
        XCTAssertEqual(copy.kind.meshData?.meshID,parent.kind.meshData?.meshID)
        let handle = try XCTUnwrap(loaded.meshes.values.first)
        XCTAssertEqual(handle.faceCount,6)
        XCTAssertEqual(handle.cornerCount,24)
        XCTAssertEqual(handle.uvLayers.count,1)
        XCTAssertEqual(try Data(contentsOf:url),first)
    }

    func testPreflightBlocksLossyGeometryAndInvalidSceneBeforeWriting() throws {
        let dir = try scratch()
        let scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objectOrder.first)
        let destination = dir.appendingPathComponent("blocked.blend")
        func denied(_ candidate: DocumentSnapshot, _ detail: String) {
            let result = BlendSave.preflight(snapshot:candidate)
            XCTAssertTrue(result.isBlocked,detail)
            XCTAssertThrowsError(try BlendSave.write(snapshot:candidate,to:destination,acceptLosses:true),detail)
            XCTAssertFalse(FileManager.default.fileExists(atPath:destination.path))
        }
        denied(.makeEmpty(),"empty")
        var changed = scene
        changed.objects[id]?.parentID = id
        denied(changed,"cycle")
        changed = scene
        changed.objects[id]?.transform.scale.x = 0
        denied(changed,"zero scale")
        changed = scene
        changed.objects[id]?.name = String(repeating:"é",count:128)
        denied(changed,"UTF-8 size")
        changed = scene
        changed.objects[id]?.name = "Camera"
        denied(changed,"duplicate")
        changed = scene
        var data = try XCTUnwrap(changed.objects[id]?.kind.meshData)
        data.modifiers.append(.init(kind:.mirror(axis:.x,weldCenter:false,weldTolerance:0,bisect:false)))
        changed.objects[id]?.kind = .mesh(data)
        denied(changed,"unsupported modifier")
        changed = scene
        changed.unknownOptionalJSON["future"] = Data()
        denied(changed,"unknown data")
    }

    func testOnlyExactCompactSDNAIsAccepted() throws {
        let dir = try scratch()
        let dest = dir.appendingPathComponent("valid.blend")
        _ = try BlendSave.write(snapshot:.makeDefault(),to:dest,acceptLosses:true)
        var bytes = try Data(contentsOf:dest)
        let area = try XCTUnwrap(bytes.range(of:BlendSchema.profile.data))
        bytes[area.upperBound-1] ^= 1
        XCTAssertThrowsError(try BlendArchive(bytes)) { issue in
            XCTAssertTrue(issue.localizedDescription.contains("SDNA layout"))
        }
    }
}
