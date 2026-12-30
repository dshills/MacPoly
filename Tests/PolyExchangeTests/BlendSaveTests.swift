import Foundation
import PolyCore
import PolyGeometry
@testable import PolyExchange
import XCTest

final class BlendSaveTests: XCTestCase {
    func testOnlySurfaceLinkOnAnInactiveOutputCannotSupplyTheMaterial() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.materials.keys.first)
        scene.materials[id]?.transmissionFactor = 0.875
        scene.materials[id]?.ior = 1.75
        let bytes = try BlendWriter(plan:.init(scene)).encode()
        let archive = try BlendArchive(bytes)
        let block = try XCTUnwrap(archive.blocks.first { $0.code == "MA" })
        let material = try archive.record(block)
        let tree = try archive.record(material.target("nodetree"))
        let output = try XCTUnwrap(tree.list("nodes",expected:"bNode").first {
            try $0.1.string("idname") == "ShaderNodeOutputMaterial"
        }?.1)
        let flag = try output.field("flag")
        let original = try material.linkedMaterial()
        XCTAssertEqual(original.transmissionFactor,0.875)
        XCTAssertEqual(original.ior,1.75)

        // Keep the only Surface link but remove its output's active bit.
        var inactive = bytes
        inactive[flag] &= ~64
        let changed = try BlendArchive(inactive)
        let record = try changed.record(block)
        let surface = try BlendSurfaceRecord(record)
        XCTAssertTrue(surface.losses.contains { $0.contains("Viewport factors") })
        XCTAssertEqual(surface.material.transmissionFactor,0)
        XCTAssertEqual(surface.material.ior,1.5)
        XCTAssertThrowsError(try record.linkedMaterial())
    }

    func testScalarGraphDoesNotReplacePrincipledTermsWithClosureDefaults() throws {
        let bytes = try BlendWriter(plan:.init(DocumentSnapshot.makeDefault())).encode()
        let archive = try BlendArchive(bytes)
        let block = try XCTUnwrap(archive.blocks.first { $0.code == "MA" })
        var base = try BlendSurfaceRecord(archive.record(block))
        base.material.roughnessFactor = 0.25
        base.material.metallicFactor = 0.875
        base.material.clearcoatFactor = 0.5
        let graph = ShaderNodeGraph(name:"Roughness group")
        var plain = base
        plain.retainGroupIfEquivalent(graph)
        XCTAssertEqual(plain.material.shaderGraph,graph)
        XCTAssertEqual(plain.losses,base.losses)

        for key in [\MaterialResource.transmissionFactor, \.ior, \.anisotropy, \.subsurfaceFactor] {
            var extended = base
            extended.material[keyPath:key] = key == \.ior ? 1.75 : 0.75
            let expected = extended.material
            extended.retainGroupIfEquivalent(graph)
            XCTAssertEqual(extended.material,expected)
            XCTAssertEqual(extended.losses.count,base.losses.count + 1)
        }
        var glowing = base
        glowing.material.emissiveFactor = [0.25,0,0]
        glowing.retainGroupIfEquivalent(graph)
        XCTAssertNil(glowing.material.shaderGraph)
        XCTAssertTrue(glowing.losses.contains { $0.contains("Scalar groups become constant") })
    }

    func testSkinLossIsSpecificToProfiles() {
        var mat = MaterialResource(name: "Surface")
        let plain = BlendSurface.losses(mat)
        mat.subsurfaceFactor = 0.45
        let legacy = BlendSurface.losses(mat)
        XCTAssertFalse((plain + legacy).contains { $0.contains("skin profile") })
        mat.skinProfile = .standard
        XCTAssertTrue(BlendSurface.losses(mat).contains { $0.contains("skin profile") })
    }

    private func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        addTeardownBlock { try? FileManager.default.removeItem(at:dir) }
        return dir
    }

    func testDetailLevelsAreReportedAsLost() throws {
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.objectOrder.first { doc.objects[$0]?.kind.meshData != nil })
        func reported() -> Bool { BlendSave.preflight(snapshot: doc).losses.contains { $0.contains("Detail levels") } }
        XCTAssertFalse(reported())
        doc.objects[id]?.gameAsset = GameAssetSpec(levels: GameAssetSpec.generatedLevels())
        XCTAssertTrue(reported())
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

    func testThreeMirrorPlanesExpandInBlenderOrder() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objectOrder.first)
        var mesh = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        mesh.modifiers = [.init(name:"Symmetry",enabled:false,kind:.mirror(axis:.x,weldCenter:false,weldTolerance:0.125,bisect:false))]
        scene.objects[id]?.kind = .mesh(mesh)
        var bytes = try BlendWriter(plan:.init(scene)).encode()
        let url = try scratch().appendingPathComponent("Octants.blend")
        let a = try BlendProject(source:url,data:bytes).archive
        let block = try XCTUnwrap(a.blocks.first { a.layouts[$0.schema].name == "MirrorModifierData" })
        let offset = try a.record(block).field("flag",size:2)
        bytes[offset] |= 16 | 32
        let converted = try BlendProject(source:url,data:bytes).convert(acceptLosses:true)
        let stack = try XCTUnwrap(converted.objects.values.compactMap { $0.kind.meshData?.modifiers }.first)
        XCTAssertEqual(stack.map(\.kind), [Axis3D.x,.z,.y].map {
            .mirror(axis:$0,weldCenter:false,weldTolerance:0.125,bisect:false)
        })
        XCTAssertEqual(Set(stack.map(\.name)).count,3)
        XCTAssertTrue(stack.allSatisfy { !$0.enabled })
        XCTAssertFalse(BlendSave.preflight(snapshot:converted).isBlocked)
    }

    func testLiveStackKeepsOrderVisibilityAndSettings() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objectOrder.first)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        data.modifiers = [
            .init(name:"Repeat",kind:.array(count:3,offset:[1,-2,3],rotationDegrees:.zero,scale:[1,1,1])),
            .init(name:"Relative",kind:.array(count:2,offset:.zero,rotationDegrees:.zero,scale:.one,relativeOffset:[1,-2,0.25])),
            .init(name:"Mixed",kind:.array(count:2,offset:[-1,0,3],rotationDegrees:.zero,scale:.one,relativeOffset:[0,1,-0.5])),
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
        XCTAssertEqual(project.inventory.schemaSHA256,BlendLimits.hash(BlendSchema.current.data))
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

    /// Each of these values crashed Cycles or EEVEE, or gave wrong output, when it was zero.
    func testSceneStatesTheSettingsThatBlenderRenderersRead() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let url = dir.appendingPathComponent("starter.blend")
        _ = try BlendSave.write(snapshot:.makeDefault(name:"Starter"),to:url,acceptLosses:true)
        let archive = try BlendArchive(Data(contentsOf:url))
        let scene = try archive.record(try XCTUnwrap(archive.blocks.first { $0.code == "SC" }))
        let render = try scene.nested("r")
        // The mapping embeds four curves. The shutter uses the first.
        let mapping = try render.nested("mblur_shutter_curve")
        let shutter = BlendRecord(archive:archive,layout:archive.layouts[try XCTUnwrap(archive.typeIndex["CurveMap"])],
                                  scope:mapping.scope,offset:try mapping.field("cm"))
        let points = try shutter.target("curve")
        XCTAssertEqual(points.count,try shutter.short("totpoint"))
        XCTAssertEqual(try (0..<3).map { try archive.record(points,$0).float("x") },[0,0.5,1])
        XCTAssertEqual(try (0..<3).map { try archive.record(points,$0).float("y") },[1,1,1])
        XCTAssertGreaterThan(try scene.nested("eevee").int("gi_irradiance_pool_size"),0)
        XCTAssertEqual(try scene.nested("view_settings").string("view_transform"),"AgX")
        for format in [try render.nested("im_format"),try render.nested("bake").nested("im_format")] {
            XCTAssertEqual(try archive.value(format.field("depth",size:1),UInt8.self),2)
        }
        let swizzle = try render.nested("bake").field("normal_swizzle",size:3)
        XCTAssertEqual(Array(archive.data[swizzle..<(swizzle+3)]),[0,1,2])
    }

    func testOnlyExactCompactSDNAIsAccepted() throws {
        let dir = try scratch()
        let dest = dir.appendingPathComponent("valid.blend")
        _ = try BlendSave.write(snapshot:.makeDefault(),to:dest,acceptLosses:true)
        var bytes = try Data(contentsOf:dest)
        let area = try XCTUnwrap(bytes.range(of:BlendSchema.current.data))
        bytes[area.upperBound-1] ^= 1
        XCTAssertThrowsError(try BlendArchive(bytes)) { issue in
            XCTAssertTrue(issue.localizedDescription.contains("SDNA layout"))
        }
    }
}

extension BlendSaveTests {
    private func texturedScene() throws -> (DocumentSnapshot,MaterialID,ImageID) {
        var scene = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(scene.objectOrder.first)
        var mesh = try XCTUnwrap(scene.objects[object]?.kind.meshData)
        let bytes = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(repeating:175,count:16),width:2,height:2).get()
        let image = ImageResource(name:"Private-source.png",format:.png,width:2,height:2,encodedBytes:bytes,
                                  originalRelativePath:"//Private-resources/Private-source.png")
        let material = MaterialResource(name:"Paint",baseColorFactor:[1,1,1,0.75],metallicFactor:0.66,roughnessFactor:0.28,
                                        baseColorTexture:.init(imageID:image.id,uvLayerID:scene.meshes[mesh.meshID]?.activeUVLayerID))
        scene.images[image.id] = image
        scene.materials[material.id] = material
        mesh.materialSlots = [material.id]
        scene.objects[object]?.kind = .mesh(mesh)
        return (scene,material.id,image.id)
    }

    func testNativePackedTexturesHaveStableBytesAndSharedImageIdentity() throws {
        let dir = try scratch()
        var (scene,_,imageID) = try texturedScene()
        let png = try XCTUnwrap(scene.images[imageID]?.encodedBytes)
        let twin = ImageResource(name:"Duplicate",format:.png,width:2,height:2,encodedBytes:png)
        let other = MaterialResource(name:"Shared",baseColorFactor:[1,1,1,1],baseColorTexture:.init(imageID:twin.id))
        scene.images[twin.id] = twin
        scene.materials[other.id] = other
        let object = try XCTUnwrap(scene.objectOrder.first)
        var data = try XCTUnwrap(scene.objects[object]?.kind.meshData)
        data.materialSlots.append(other.id)
        data.modifiers = [.init(name:"Reflect",kind:.mirror(axis:.x,weldCenter:false,weldTolerance:0.001,bisect:false))]
        scene.objects[object]?.kind = .mesh(data)
        let first = dir.appendingPathComponent("First.blend"), second = dir.appendingPathComponent("Second.blend")
        let report = try BlendSave.write(snapshot:scene,to:first,acceptLosses:true)
        XCTAssertTrue(report.notes.contains { $0.contains("Embedding 1") })
        _ = try BlendSave.write(snapshot:scene,to:second,acceptLosses:true)
        let saved = try Data(contentsOf:first)
        XCTAssertEqual(saved,try Data(contentsOf:second))
        XCTAssertNil(saved.range(of:Data("Private-".utf8)))
        let project = try BlendProject(from:first)
        XCTAssertEqual(project.inventory.structures["Image"],1)
        // Every material has a tree: Paint, Shared and the untextured Study slot.
        XCTAssertEqual(project.inventory.structures["bNodeTree"],project.inventory.structures["Material"])
        let copy = try project.convert(acceptLosses:true)
        XCTAssertEqual(copy.images.count,1)
        XCTAssertEqual(copy.images.values.first?.encodedBytes,png)
        let material = try XCTUnwrap(copy.materials.values.first { $0.name == "Paint" })
        let shared = try XCTUnwrap(copy.materials.values.first { $0.name == "Shared" })
        XCTAssertEqual(try XCTUnwrap(material.baseColorTexture?.imageID),shared.baseColorTexture?.imageID)
        XCTAssertEqual(material.baseColorFactor.w,0.75,accuracy:1e-6)
        XCTAssertEqual(material.metallicFactor,0.66,accuracy:1e-6)
        XCTAssertEqual(material.roughnessFactor,0.28,accuracy:1e-6)
        XCTAssertEqual(copy.objects.values.compactMap { $0.kind.meshData?.modifiers.first?.name }.first,"Reflect")
    }

    /// Every slot returns through its Blender nodes with the same numbers.
    func testEveryMaterialSlotRoundTrips() throws {
        let (scene,mat,colorID) = try texturedScene()
        var input = scene
        func image(_ name: String, _ texel: [UInt8]) throws -> ImageID {
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8:Data((0..<4).flatMap { _ in texel }),width:2,height:2).get()
            let item = ImageResource(name:name,format:.png,width:2,height:2,encodedBytes:png)
            input.images[item.id] = item
            return item.id
        }
        let orm = try image("orm",[200,90,40,255]), bumps = try image("bumps",[140,100,250,255]), glow = try image("glow",[9,80,160,255])
        var paint = try XCTUnwrap(input.materials[mat])
        paint.baseColorFactor = [0.9,0.6,0.3,0.8]
        paint.metallicFactor = 0.75
        paint.roughnessFactor = 0.5
        paint.occlusionStrength = 0.6
        paint.normalScale = 1.5
        paint.emissiveFactor = [3,1.5,0.6]
        paint.alphaMode = .mask(cutoff:0.35)
        paint.doubleSided = true
        paint.clearcoatFactor = 0.5
        paint.clearcoatRoughness = 0.25
        paint.transmissionFactor = 0.3
        paint.ior = 1.33
        paint.metallicRoughnessTexture = .init(imageID:orm)
        paint.occlusionTexture = .init(imageID:orm)
        paint.normalTexture = .init(imageID:bumps)
        paint.emissiveTexture = .init(imageID:glow,wrapS:.clampToEdge,wrapT:.clampToEdge)
        input.materials[mat] = paint
        let url = try scratch().appendingPathComponent("Slots.blend")
        let report = try BlendSave.write(snapshot:input,to:url,acceptLosses:true)
        XCTAssertEqual(report.losses.filter { $0.contains("Paint") }.count,1,"Only normal strength is reviewed. \(report.losses)")
        let project = try BlendProject(from:url)
        XCTAssertEqual(project.inventory.structures["Image"],4,"Roughness, metallic and occlusion share one image.")
        let copy = try project.convert(acceptLosses:true)
        let result = try XCTUnwrap(copy.materials.values.first { $0.name == "Paint" })
        for slot in BlendSurface.Slot.allCases {
            let old = try XCTUnwrap(paint[keyPath:slot.path]), new = try XCTUnwrap(result[keyPath:slot.path],slot.label)
            XCTAssertEqual(copy.images[new.imageID]?.sha256,input.images[old.imageID]?.sha256,slot.label)
            XCTAssertEqual(new.wrapS,old.wrapS,slot.label)
        }
        XCTAssertNotNil(input.images[colorID])
        for i in 0..<4 { XCTAssertEqual(result.baseColorFactor[i],paint.baseColorFactor[i],accuracy:1e-6) }
        for i in 0..<3 { XCTAssertEqual(result.emissiveFactor[i],paint.emissiveFactor[i],accuracy:1e-6) }
        for key in [\MaterialResource.metallicFactor,\.roughnessFactor,\.occlusionStrength,\.normalScale,\.clearcoatFactor,
                    \.clearcoatRoughness,\.transmissionFactor,\.ior] {
            XCTAssertEqual(result[keyPath:key],paint[keyPath:key],accuracy:1e-6)
        }
        guard case .mask(let cutoff) = result.alphaMode else { return XCTFail("Expected a cutout.") }
        XCTAssertEqual(cutoff,0.35,accuracy:1e-6)
        XCTAssertTrue(result.doubleSided)

        // The same file with Blender's default convention holds inverted green.
        var bytes = try Data(contentsOf:url)
        let archive = try BlendArchive(bytes)
        let settings = try archive.record(try XCTUnwrap(archive.blocks.first {
            archive.layouts[$0.schema].name == "NodeShaderNormalMap"
        }))
        let field = try settings.field("convention")
        XCTAssertEqual(bytes[field],1)
        bytes[field] = 0
        let other = url.deletingLastPathComponent().appendingPathComponent("OpenGL.blend")
        try bytes.write(to:other)
        let flipped = try BlendProject(from:other).convert(acceptLosses:true)
        let normal = try XCTUnwrap(flipped.materials.values.first { $0.name == "Paint" }?.normalTexture)
        let pixels = try XCTUnwrap(ColorService.decodeRGBA8(data:XCTUnwrap(flipped.images[normal.imageID]).encodedBytes,isSRGB:false)).bytes
        XCTAssertEqual(Array(pixels.prefix(4)),[140,155,250,255])
    }

    func testTintSamplerAndTilesSurviveAndDamagedImagesNeverPublish() throws {
        let (input,mat,id) = try texturedScene()
        let directory = try scratch()
        for i in 0..<4 {
            var scene = input
            switch i {
            case 0: scene.materials[mat]?.baseColorFactor.x = 0.5
            case 1:
                scene.materials[mat]?.baseColorTexture?.minFilter = .nearest
                scene.materials[mat]?.baseColorTexture?.magFilter = .nearest
            case 2: scene.materials[mat]?.baseColorTexture?.uvLayerID = 999
            default: scene.materials[mat]?.baseColorTexture?.udimTiles = [1002:id]
            }
            let url = directory.appendingPathComponent("Bound-\(i).blend")
            let report = BlendSave.preflight(snapshot:scene)
            // Only the missing UV layer changes what the artist sees.
            XCTAssertEqual(report.losses.contains { $0.contains("Paint") },i == 2,"\(report.losses)")
            XCTAssertThrowsError(try BlendSave.write(snapshot:scene,to:url))
            _ = try BlendSave.write(snapshot:scene,to:url,acceptLosses:true)
            let copy = try BlendProject(from:url).convert(acceptLosses:true)
            let paint = try XCTUnwrap(copy.materials.values.first { $0.name == "Paint" })
            let binding = try XCTUnwrap(paint.baseColorTexture)
            XCTAssertEqual(copy.images[binding.imageID]?.sha256,scene.images[id]?.sha256)
            XCTAssertEqual(paint.baseColorFactor.x,i == 0 ? 0.5 : 1,accuracy:1e-6)
            XCTAssertEqual(binding.magFilter == .nearest,i == 1)
            XCTAssertEqual(binding.udimTiles?.keys.sorted(),i == 3 ? [1001,1002] : nil)
        }
        for i in 0..<4 {
            var scene = input
            switch i {
            case 0: scene.images[id] = nil
            case 1: scene.images[id]?.sha256 = "wrong"
            case 2: scene.images[id]?.width = 3
            default:
                let truncated = Data(try XCTUnwrap(scene.images[id]).encodedBytes.prefix(24))
                scene.images[id]?.encodedBytes = truncated
                scene.images[id]?.sha256 = ImageResource.computeSHA256Hex(truncated)
            }
            let url = directory.appendingPathComponent("Blocked.blend")
            XCTAssertThrowsError(try BlendSave.write(snapshot:scene,to:url,acceptLosses:true))
            XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
        }
    }
}

extension BlendSaveTests {
    private func sheet(rim: Bool = true, enabled: Bool = true, segments: UInt32 = 1) -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name:"Sheet")
        let mesh = MeshHandle.plane(segX:segments)
        let shell = ModifierSpec(name:"Shell",enabled:enabled,kind:.solidify(thickness:0.01,offset:-1,createRim:rim))
        let object = SceneObject(name:"Panel",collectionID:doc.rootCollectionID,
                                 kind:.mesh(.init(meshID:mesh.meshID,materialSlots:[],modifiers:[shell])))
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        doc.meshes[mesh.meshID] = mesh
        return doc
    }

    func testSolidifyLiveSaveAndExclusiveThicknessEdit() throws {
        XCTAssertEqual(BlendLimits.hash(BlendSchema.current.data),"0e5ad644c61b784c68b9a4aff0bbad943ea21d5c054fea401c55da71dbec4b9f")
        let path = "OBPanel/modifier/Shell/thickness"
        for (rim,enabled,segments) in [(true,true,1),(false,true,1),(true,false,1),(true,true,2)] {
            let doc = sheet(rim:rim,enabled:enabled,segments:UInt32(segments))
            let dir = try scratch(), source = dir.appendingPathComponent("source.blend")
            let target = dir.appendingPathComponent("edited.blend")
            XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:source))
            _ = try BlendSave.write(snapshot:doc,to:source,acceptLosses:true)
            let bytes = try Data(contentsOf:source), project = try BlendProject(from:source)
            XCTAssertEqual(project.inventory.schemaSHA256,BlendLimits.hash(BlendSchema.solidify.data))
            XCTAssertEqual(project.inventory.controls.first { $0.path == path }?.value,Double(Float(0.01)))
            let digest = project.inventory.sourceSHA256
            for bad in [-1,0,1e-8,0.101,Double.greatestFiniteMagnitude,.nan,.infinity] {
                XCTAssertThrowsError(try project.writeCopy(.init(sourceSHA256:digest,values:[path:bad]),to:target))
            }
            XCTAssertThrowsError(try project.writeCopy(.init(sourceSHA256:"stale",values:[path:0.025]),to:target))
            XCTAssertThrowsError(try project.writeCopy(.init(sourceSHA256:digest,values:[path:0.025,"OBPanel/location.Y":1e6]),to:target))
            XCTAssertFalse(FileManager.default.fileExists(atPath:target.path))
            let edits = BlendChanges(sourceSHA256:digest,values:[path:0.025])
            try project.writeCopy(edits,to:target)
            let block = try XCTUnwrap(project.archive.blocks.first { project.archive.layouts[$0.schema].name == "SolidifyModifierData" })
            let offset = try project.archive.record(block).field("offset",size:4)
            var expected = bytes
            withUnsafeBytes(of:Float(0.025).bitPattern.littleEndian) { expected.replaceSubrange(offset..<offset+4,with:$0) }
            XCTAssertEqual(try Data(contentsOf:target),expected)
            XCTAssertThrowsError(try project.writeCopy(edits,to:target))
            let copy = try BlendProject(from:target).convert(acceptLosses:true)
            let data = try XCTUnwrap(copy.objects.values.first?.kind.meshData)
            XCTAssertEqual(data.modifiers.count,1)
            XCTAssertEqual(data.modifiers[0].name,"Shell")
            XCTAssertEqual(data.modifiers[0].enabled,enabled)
            XCTAssertEqual(data.modifiers[0].kind,.solidify(thickness:Double(Float(0.025)),offset:-1,createRim:rim))
            XCTAssertEqual(copy.meshes[data.meshID]?.faceCount,segments)
            XCTAssertEqual(try Data(contentsOf:source),bytes)
            XCTAssertEqual(doc.objects.values.first?.kind.meshData?.modifiers.first?.kind,
                           .solidify(thickness:0.01,offset:-1,createRim:rim))
        }
    }

    func testSolidifyMinimumEdgeAtBlenderPrecision() throws {
        let shell = ModifierKind.solidify(thickness:0.015625,offset:-1,createRim:true)
        func check(_ x: Double, _ width: Double, blocked: Bool) throws {
            let label = "x=\(x), width=\(width)"
            let positions: [SIMD3<Double>] = [[x,0,1],[x+width,0,1],[x+width,0,-1],[x,0,-1]]
            let mesh = try MeshHandle.buildFromRaw(positions:positions,faceCornerCounts:[4],faceVertexIndices:[0,1,2,3],
                                                   cornerUVs:[[0,0],[1,0],[1,1],[0,1]]).get().mesh
            var doc = sheet()
            let id = doc.objectOrder[0]
            var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
            data.meshID = mesh.meshID
            data.modifiers[0].kind = shell
            doc.meshes = [mesh.meshID:mesh]
            doc.objects[id]?.kind = .mesh(data)
            let dir = try scratch(), url = dir.appendingPathComponent("Sheet.blend")
            let report = BlendSave.preflight(snapshot:doc)
            XCTAssertEqual(report.isBlocked,blocked,label)
            if blocked {
                XCTAssertTrue(report.errors.contains { $0.contains("Solidify") && $0.contains("0.001") && $0.contains("Float32") },label)
                XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:true)) { error in
                    XCTAssertEqual(error as? ExchangeError,.unsupportedFeature(report.errors.joined(separator:" ")),label)
                }
                XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath:dir.path).isEmpty,label)
            } else {
                try BlendSave.write(snapshot:doc,to:url,acceptLosses:true)
                let copy = try BlendProject(from:url).convert(acceptLosses:true)
                XCTAssertEqual(copy.objects.values.first?.kind.meshData?.modifiers.first?.kind,shell,label)
                let cage = try XCTUnwrap(copy.meshes.values.first)
                XCTAssertEqual(cage.uvLayers.count,1,label)
                XCTAssertEqual(cage.faceCount,1,label)
                XCTAssertEqual(cage.vertices.map { $0.position.x },positions.map { Double(Float($0.x)) },label)
                try BlendSave.write(snapshot:copy,to:dir.appendingPathComponent("Resaved.blend"),acceptLosses:true)
            }
            XCTAssertEqual(doc.meshes[mesh.meshID]?.vertices.map { SIMD3($0.position.x,$0.position.y,$0.position.z) },positions,label)
            XCTAssertEqual(doc.objects[id]?.kind.meshData?.modifiers,data.modifiers,label)
        }

        for x in [0.0,7.75,-7.75,7.75+2e-7,-7.75+2e-7] {
            try check(x,0.00099,blocked:true)
            try check(x,0.001,blocked:abs(x) == 7.75)
            try check(x,0.001001,blocked:false)
            try check(x,0.125,blocked:false)
        }
        // These widths round up to more than 1 mm in Blender but start below the minimum.
        for x in [7.75+2e-7,-7.75+2e-7] { try check(x,0.00099999,blocked:true) }
    }

    func testSolidifyRefusesUnsupportedAuthoringEvenWithLosses() throws {
        let url = try scratch().appendingPathComponent("rejected.blend")
        func denied(_ edit:(inout DocumentSnapshot,inout MeshObjectData)->Void) throws {
            var doc = sheet()
            let id = try XCTUnwrap(doc.objectOrder.first)
            var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
            edit(&doc,&data)
            doc.objects[id]?.kind = .mesh(data)
            XCTAssertTrue(BlendSave.preflight(snapshot:doc).isBlocked)
            XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:true))
            XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
        }
        for value in [0,-1,1e-8,1,.nan,.infinity] {
            try denied { _,data in data.modifiers[0].kind = .solidify(thickness:value,offset:-1,createRim:true) }
        }
        try denied { _,data in data.modifiers[0].kind = .solidify(thickness:0.01,offset:0,createRim:true) }
        try denied { _,data in data.modifiers[0].hiddenIn = .canvas }
        try denied { _,data in data.modifiers[0].reach = .init(.mask) }
        try denied { _,data in data.vertexGroups = [.init(name:"Weights")] }
        try denied { _,data in data.modifiers.append(.init(name:"Second",kind:data.modifiers[0].kind)) }
        try denied { doc,_ in
            let clip = AnimationClip(name:"Animated",endFrame:10)
            doc.clips[clip.id] = clip
        }
        try denied { doc,_ in doc.objects[doc.objectOrder[0]]?.transform.translation.y = 1e6 }
        try denied { doc,data in
            let twin = SceneObject(name:"Twin",collectionID:doc.rootCollectionID,kind:.mesh(.init(meshID:data.meshID,materialSlots:[])))
            doc.objects[twin.id] = twin
            doc.objectOrder.append(twin.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(twin.id)
        }
        for p: SIMD3<Double> in [[2,1,1],[1.5,0,1],[2,0,1]] {
            let height = p == [2,0,1] ? 1e6 : 0.0
            let mesh = try MeshHandle.buildFromRaw(positions:[[-1,height,1],[1,height,1],[1,height,-1],[-1,height,-1],
                                                          p+[0,height,0],[2,height,-1]],
                faceCornerCounts:[4,4],faceVertexIndices:[0,1,2,3,1,4,5,2],
                cornerUVs:Array(repeating:.zero,count:8)).get().mesh
            try denied { doc,data in doc.meshes = [mesh.meshID:mesh]; data.meshID = mesh.meshID }
        }
    }

    func testSolidifyUnqualifiedRecordsStayInArchive() throws {
        let url = try scratch().appendingPathComponent("input.blend")
        let bytes = try BlendWriter(plan:.init(sheet())).encode()
        let a = try BlendArchive(bytes)
        let block = try XCTUnwrap(a.blocks.first { a.layouts[$0.schema].name == "SolidifyModifierData" })
        let record = try a.record(block), base = try record.nested("modifier")
        for (item,field,byte) in [(record,"mode",UInt8(1)),(record,"flag",3),(record,"defgrp_name",65),
                                  (record,"nonmanifold_boundary_mode",1),(record,"mat_ofs_rim",1),
                                  (record,"crease_outer",1),(record,"offset_clamp",1),(record,"bevel_convex",1),
                                  (base,"mode",3),(base,"mode",5),(base,"mode",6),(base,"mode",15)] {
            var bad = bytes
            bad[try item.field(field)] = byte
            let project = try BlendProject(source:url,data:bad)
            XCTAssertTrue(project.inventory.conversionLosses.contains { $0.contains("SolidifyModifierData") })
            XCTAssertFalse(project.inventory.controls.contains { $0.path.hasSuffix("/thickness") })
            XCTAssertThrowsError(try project.convert())
            let cage = try project.convert(acceptLosses:true)
            XCTAssertEqual(cage.objects.values.first?.kind.meshData?.modifiers,[])
        }
        for field in ["type","next","prev"] {
            var bad = bytes
            bad[try base.field(field)] = 1
            XCTAssertThrowsError(try BlendProject(source:url,data:bad))
        }
        let mesh = try a.record(XCTUnwrap(a.blocks.first { $0.code == "ME" }))
        let attrs = try mesh.nested("attribute_storage").target("dna_attributes")
        for i in 0..<attrs.count {
            let item = try a.record(attrs,i), name = try item.target("name")
            let label = try a.string(name.start,name.length)
            if label == ".edge_verts" || label == ".corner_edge" {
                var bad = bytes
                let array = try a.record(item.target("data"))
                bad[try array.target("data").start] = 255
                XCTAssertThrowsError(try BlendProject(source:url,data:bad))
            }
        }
        var bad = bytes
        let offset = try record.field("offset",size:4)
        bad.replaceSubrange(offset..<offset+4,with:[0,0,128,127])
        XCTAssertThrowsError(try BlendProject(source:url,data:bad))
        bad = bytes
        let dna = try XCTUnwrap(bad.range(of:BlendSchema.solidify.data))
        bad[dna.upperBound-1] ^= 1
        XCTAssertThrowsError(try BlendArchive(bad))
    }
}

extension BlendSaveTests {
    private func cageScene(_ mesh: MeshHandle, _ stacks: [[ModifierSpec]]) -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty()
        doc.meshes[mesh.meshID] = mesh
        doc.meshNames[mesh.meshID] = "Cage"
        for (i, stack) in stacks.enumerated() {
            let object = SceneObject(name:"Sheet \(i)", collectionID:doc.rootCollectionID,
                                     kind:.mesh(.init(meshID:mesh.meshID, modifiers:stack)))
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        return doc
    }

    private func liftedPlane() throws -> (mesh: MeshHandle, diagonal: UInt64) {
        let plane = MeshHandle.plane(width:2, depth:2)
        let move = Transform(translation:[0,0.25,0]).matrix
        let mesh = try plane.transformVertices(vertexIDs:[plane.vertices[0].id], transform:move, pivot:.zero).get().mesh
        let diagonal = try XCTUnwrap(mesh.edges.first { edge in !plane.edges.contains { $0.id == edge.id } })
        XCTAssertEqual(mesh.preflightSubdivide(levels:1).estimatedFaces, 4)
        XCTAssertEqual(mesh.preflightSubdivide(levels:1, useSplitHistory:false).estimatedFaces, 6)
        return (mesh, diagonal.id)
    }

    private func expectSplitRefusal(_ scene: DocumentSnapshot, object: String, editable: Bool = false) throws {
        let file = try scratch().appendingPathComponent("Cage.blend")
        let hash = scene.semanticHash()
        let mesh = try XCTUnwrap(scene.meshes.values.first)
        let original = try mesh.encodeMPMesh().get()
        let errors = BlendSave.preflight(snapshot:scene, editableMotion:editable).errors
        XCTAssertEqual(errors.count, 1, errors.description)
        let message = try XCTUnwrap(errors.first)
        for phrase in [object, "quads", "triangles", "Apply “Smooth”"] {
            XCTAssertTrue(message.contains(phrase), message)
        }
        for existing in [false, true] {
            let sentinel = Data("Existing project".utf8)
            if existing { try sentinel.write(to:file) }
            XCTAssertThrowsError(try BlendSave.write(snapshot:scene, to:file, acceptLosses:true, editableMotion:editable)) {
                XCTAssertEqual($0 as? ExchangeError, .unsupportedFeature(message))
            }
            if existing { XCTAssertEqual(try Data(contentsOf:file), sentinel) }
            else { XCTAssertFalse(FileManager.default.fileExists(atPath:file.path)) }
        }
        XCTAssertEqual(try mesh.encodeMPMesh().get(), original)
        XCTAssertEqual(scene.semanticHash(), hash)
    }

    func testSplitSubdivisionRefusalChecksBothLevelsAndEachUser() throws {
        let mesh = try liftedPlane().mesh
        let array = ModifierSpec(kind:.array(count:2, offset:[5,0,0], rotationDegrees:.zero, scale:.one))
        let mirror = ModifierSpec(kind:.mirror(axis:.x, weldCenter:false, weldTolerance:0, bisect:false))
        let zero = ModifierSpec(name:"Pass", kind:.subdivide(levels:0, viewportLevels:0, preserveBoundaries:true))
        let hiddenWeld = ModifierSpec(kind:.mirror(axis:.x, weldCenter:true, weldTolerance:0.125, bisect:false),
                                      hiddenIn:.canvas)
        let smooth = ModifierSpec(name:"Smooth", kind:.subdivide(levels:1, viewportLevels:nil, preserveBoundaries:true))
        try expectSplitRefusal(cageScene(mesh, [[hiddenWeld,smooth]]), object:"Sheet 0")
        for (final, canvas) in [(1,1), (1,0), (0,1)] {
            let live = ModifierSpec(name:"Smooth", kind:.subdivide(levels:final, viewportLevels:canvas, preserveBoundaries:true))
            try expectSplitRefusal(cageScene(mesh, [[live]]), object:"Sheet 0")
            let shared = cageScene(mesh, [[], [zero,array,mirror,live]])
            try expectSplitRefusal(shared, object:"Sheet 1")
        }
    }

    func testSplitSubdivisionAllowsUnchangedStacksAndAuthoredTriangles() throws {
        let (mesh, diagonal) = try liftedPlane()
        let seam = try mesh.setEdgeFlags(edgeIDs:[diagonal], setFlags:UInt32(PG_EDGE_SEAM.rawValue)).get().mesh
        XCTAssertTrue(seam.hasQuadSplits)
        let explicit = try mesh.commitTriangulate().get().mesh
        let applied = try mesh.applySubdivide(levels:1, preserveBoundaries:true).get().mesh
        XCTAssertFalse(explicit.hasQuadSplits)
        XCTAssertFalse(applied.hasQuadSplits)
        let live = ModifierSpec(name:"Smooth", kind:.subdivide(levels:1, viewportLevels:1, preserveBoundaries:true))
        var off = live
        off.enabled = false
        let zero = ModifierSpec(kind:.subdivide(levels:0, viewportLevels:0, preserveBoundaries:true))
        let weld = ModifierSpec(kind:.mirror(axis:.x, weldCenter:true, weldTolerance:0.125, bisect:false))
        for scene in [cageScene(MeshHandle.plane(), [[live]]), cageScene(explicit, [[live]]),
                      cageScene(applied, [[], [live]]), cageScene(seam, [[live]]),
                      cageScene(mesh, [[], [off], [zero], [weld,live]])] {
            let url = try scratch().appendingPathComponent("Allowed.blend")
            let report = BlendSave.preflight(snapshot:scene)
            XCTAssertFalse(report.isBlocked, report.errors.description)
            try BlendSave.write(snapshot:scene, to:url, acceptLosses:true)
            let copy = try BlendProject(from:url).convert(acceptLosses:true)
            XCTAssertEqual(copy.meshes.count, 1)
            for source in scene.objects.values {
                let saved = try XCTUnwrap(copy.objects.values.first { $0.name == source.name }?.kind.meshData)
                XCTAssertEqual(saved.modifiers.map(\.kind), source.kind.meshData?.modifiers.map(\.kind))
                XCTAssertEqual(saved.modifiers.map(\.enabled), source.kind.meshData?.modifiers.map(\.enabled))
            }
        }
    }

    func testSplitSubdivisionCanBecomeActiveBetweenPoses() throws {
        let (mesh, diagonal) = try liftedPlane()
        let endpoint = try XCTUnwrap(mesh.edges.first { $0.id == diagonal }?.v0)
        let point = try XCTUnwrap(mesh.vertices.first { $0.id == endpoint }).position
        let move = SIMD3(-1.25 * point.x, 0, -1.25 * point.z)
        let bent = try mesh.transformVertices(vertexIDs:[endpoint], transform:Transform(translation:move).matrix, pivot:.zero).get().mesh
        XCTAssertEqual(bent.preflightSubdivide(levels:1).estimatedFaces, 6)
        let live = ModifierSpec(name:"Smooth", kind:.subdivide(levels:1, viewportLevels:nil, preserveBoundaries:true))
        var doc = cageScene(bent, [[live]])
        XCTAssertFalse(BlendSave.preflight(snapshot:doc).isBlocked)
        let id = doc.objectOrder[0]
        var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        let key = ShapeKey(name:"Straighten", vertexDeltas:[endpoint:-move])
        data.shapeKeys = [key]
        doc.objects[id]?.kind = .mesh(data)
        var clip = AnimationClip(name:"Bend", fps:24, startFrame:0, endFrame:4)
        clip.tracks = [.init(target:.shapeKeyWeight(id,key.id), keyframes:[0,2,4].map { frame in
            .init(tick:clip.tick(atFrame:frame), value:.scalar(frame == 2 ? 1 : 0), interpolation:.linear)
        })]
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        for editable in [false, true] { try expectSplitRefusal(doc, object:"Sheet 0", editable:editable) }
    }
}
