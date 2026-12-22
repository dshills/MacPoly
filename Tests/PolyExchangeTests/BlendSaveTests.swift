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

        // A fractional weight is editable, but an out-of-range attribute is malformed.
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
                let fractional = try BlendProject(source:url,data:data).convert(acceptLosses:true)
                let cage = try XCTUnwrap(fractional.meshes.values.first)
                XCTAssertTrue(cage.edges.contains { pg_edge_crease_weight($0.flags) == 0.5 })
                data.replaceSubrange(d.start..<(d.start+4),with:[0,0,192,63])
            }
        }
        let malformed = try BlendProject(source:url,data:data)
        XCTAssertThrowsError(try malformed.convert(acceptLosses:true)) { error in
            XCTAssertTrue(String(describing:error).contains("crease weight"))
        }
    }

    func testWeightedCreaseEditSubdivisionAndPersistence() throws {
        let base = try XCTUnwrap(DocumentSnapshot.makeDefault().meshes.values.first)
        let ids = [base.edges[0].id]
        let marks = UInt32(PG_EDGE_SEAM.rawValue | PG_EDGE_SHARP.rawValue)
        let crease = UInt32(PG_EDGE_CREASE.rawValue)
        let smooth = try base.setEdgeFlags(edgeIDs:ids,setFlags:marks).get().mesh
        let half = try smooth.settingCreases(edgeIDs:ids,weights:[0.5])
        let full = try half.setEdgeFlags(edgeIDs:ids,setFlags:crease).get().mesh
        let cleared = try half.setEdgeFlags(edgeIDs:ids,clearFlags:crease).get().mesh
        XCTAssertEqual(smooth.edges[0].flags,marks)
        XCTAssertEqual(cleared.edges[0].flags,marks)
        XCTAssertEqual(full.edges[0].flags,marks | crease)
        XCTAssertEqual(pg_edge_crease_weight(half.edges[0].flags),0.5)
        XCTAssertEqual(half.edges[0].flags & marks, marks)
        for weight: Float in [-0.1,1.1,.nan,.infinity] {
            XCTAssertThrowsError(try half.settingCreases(edgeIDs:ids,weights:[weight]))
        }
        let weights: [Float] = [0,0.375,0.65,0.93,Float(1).nextDown,1]
        let varied = try half.settingCreases(edgeIDs:half.edges.prefix(weights.count).map(\.id),weights:weights)
        let restored = try MeshHandle.decodeMPMesh(data:varied.encodeMPMesh().get()).get().mesh
        XCTAssertEqual(restored.edges.prefix(weights.count).map { pg_edge_crease_weight($0.flags) },weights)
        func point(_ cage:MeshHandle) throws -> SIMD3<Double> {
            let refined = try cage.applySubdivide(levels:1,preserveBoundaries:true).get().mesh
            let p = refined.vertices[cage.vertexCount].position
            return [p.x,p.y,p.z]
        }
        let a = try point(smooth), b = try point(full)
        XCTAssertNotEqual(a,b)
        XCTAssertEqual(try point(half),(a+b)/2)
    }

    func testLiveStackKeepsOrderVisibilityAndSettings() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objectOrder.first)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        data.modifiers = [
            .init(name:"Repeat",kind:.array(count:3,offset:[1,-2,3],rotationDegrees:.zero,scale:[1,1,1])),
            .init(name:"Reflect",kind:.mirror(axis:.z,weldCenter:true,weldTolerance:0.125,bisect:false)),
            .init(name:"Refine",kind:.subdivide(levels:2,viewportLevels:1,preserveBoundaries:true)),
            .init(name:"Optional",enabled:false,kind:.subdivide(levels:1,viewportLevels:2,preserveBoundaries:true))
        ]
        scene.objects[id]?.kind = .mesh(data)
        let url = try scratch().appendingPathComponent("Stack.blend")
        _ = try BlendSave.write(snapshot:scene,to:url,acceptLosses:true)
        let result = try BlendProject(from:url).convert(acceptLosses:true)
        let stack = try XCTUnwrap(result.objects.values.compactMap { $0.kind.meshData?.modifiers }.first)
        XCTAssertEqual(stack.map(\.name),data.modifiers.map(\.name))
        XCTAssertEqual(stack.map(\.enabled),data.modifiers.map(\.enabled))
        XCTAssertEqual(stack.map(\.kind),data.modifiers.map(\.kind))
        data.modifiers = (0..<10).map { i in
            .init(name:"Copy \(i)",kind:.array(count:1000,offset:[1,0,0],rotationDegrees:.zero,scale:[1,1,1]))
        }
        scene.objects[id]?.kind = .mesh(data)
        XCTAssertTrue(BlendSave.preflight(snapshot:scene).errors.contains { $0.contains("16 million") })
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
        data.modifiers.append(.init(kind:.mirror(axis:.x,weldCenter:false,weldTolerance:0,bisect:true)))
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
