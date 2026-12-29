import Foundation
import PolyCore
@testable import PolyExchange
import XCTest

final class BlendProjectTests: XCTestCase {
    private func rejected(_ bytes: Data, contains detail: String? = nil) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:dir) }
        let input = dir.appendingPathComponent("source.blend")
        try bytes.write(to:input)
        XCTAssertThrowsError(try BlendProject(from:input)) { error in
            if let detail { XCTAssertTrue(error.localizedDescription.contains(detail),error.localizedDescription) }
        }
        XCTAssertEqual(try Data(contentsOf:input),bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:dir.path),["source.blend"])
    }

    func testSplitNormalReviewDistinguishesUVNamesAndWarnsOncePerMesh() throws {
        var doc = DocumentSnapshot.makeDefault()
        let left = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil })
        let data = try XCTUnwrap(left.kind.meshData)
        let right = SceneObject(name:"Twin",collectionID:doc.rootCollectionID,kind:.mesh(data))
        doc.objects = [left.id:left,right.id:right]
        doc.objectOrder = [left.id,right.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        doc.renderSettings.activeCameraID = nil
        let mesh = try XCTUnwrap(doc.meshes[data.meshID])
        doc.meshes[data.meshID] = try mesh.renamingLayer(0,color:false,name:"custom_normal")
        doc.meshNames[data.meshID] = "Panel"
        let source = URL(fileURLWithPath:"Panel.blend")
        let original = try BlendWriter(plan:.init(doc)).encode()
        let uv = try BlendProject(source:source,data:original)
        XCTAssertTrue(uv.inventory.conversionLosses.isEmpty)
        XCTAssertEqual(try uv.convert().meshes.values.first?.uvLayers.first?.name,"custom_normal")

        // Give the descriptor Blender's INT16_2D corner type. Use the existing
        // four-byte-per-corner payload as a stand-in for the omitted values.
        let archive = uv.archive
        let block = try XCTUnwrap(archive.blocks.first { $0.code == "ME" })
        let table = try archive.record(block).meshAttributes()
        let entries = try (0..<table.count).map { try archive.record(table,$0) }
        func attribute(_ name:String) throws -> BlendRecord {
            try XCTUnwrap(entries.first {
                let label = try $0.target("name")
                return try archive.string(label.start,label.length) == name
            })
        }
        let normals = try attribute("custom_normal")
        var bytes = original
        bytes[try normals.field("data_type")] = 2
        let dest = try normals.field("data"), src = try attribute(".corner_vert").field("data")
        bytes.replaceSubrange(dest..<(dest+8),with:original[src..<(src+8)])
        let project = try BlendProject(source:source,data:bytes)
        XCTAssertEqual(project.inventory.conversionLosses.count,1)
        XCTAssertTrue(project.inventory.conversionLosses.first?.hasPrefix("Mesh Panel has custom split normals.") == true)
        XCTAssertThrowsError(try project.convert()) { error in
            guard case ExchangeError.unsupportedFeature(let message) = error else { return XCTFail("Expected loss refusal") }
            XCTAssertTrue(message.contains("custom split normals"))
        }
        let approved = try project.convert(acceptLosses:true)
        XCTAssertEqual(approved.objects.count,2)
        XCTAssertEqual(approved.meshes.count,1)
        XCTAssertEqual(approved.meshes.values.first?.faceCount,mesh.faceCount)
        bytes[try normals.field("domain")] = 1
        XCTAssertTrue(try BlendProject(source:source,data:bytes).inventory.conversionLosses.isEmpty)
    }

    func testLinkedObjectIsOmittedButLinkedMeshBlocksConversion() throws {
        var doc = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil })
        doc.objects = [cube.id:cube]
        doc.objectOrder = [cube.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [cube.id]
        doc.renderSettings.activeCameraID = nil
        let source = URL(fileURLWithPath:"Linked.blend")
        let plan = BlendSavePlan(doc)
        let writer = BlendWriter(plan:plan)
        // ID references deliberately lack a readable library descriptor. They
        // still tell us the object or mesh name, never the object's subtype.
        let objectID = 9_200_001, meshID = 9_200_002
        try writer.block("ID","ID",objectID,["name":.str("OBRemote"),"lib":.i(42)])
        try writer.block("ID","ID",meshID,["name":.str("MEPanel"),"lib":.i(42)])
        var bytes = try writer.encode()
        let linked = try BlendProject(source:source,data:bytes)
        let losses = linked.inventory.conversionLosses
        XCTAssertTrue(losses.contains { $0.hasPrefix("Linked object “Remote” stays in Blender") })
        XCTAssertFalse(losses.contains { $0.contains("linked mesh") || $0.contains("has custom split normals") })
        XCTAssertThrowsError(try linked.convert())
        let copy = try linked.convert(acceptLosses:true)
        XCTAssertEqual(copy.objects.values.map(\.name),[cube.name])
        XCTAssertEqual(copy.meshes.count,1)

        // A local user directly referencing the mesh stub cannot be converted.
        let archive = linked.archive
        let block = try archive.target(UInt64(XCTUnwrap(plan.addresses[cube.id])),scope:-1)
        let offset = try archive.record(block).field("data",size:8)
        var address = Data()
        address.blendInt(meshID,8)
        bytes.replaceSubrange(offset..<(offset+8),with:address)
        let unavailable = try BlendProject(source:source,data:bytes)
        let reason = try XCTUnwrap(unavailable.inventory.conversionLosses.first { $0.contains("linked mesh") })
        XCTAssertTrue(reason.hasPrefix("Object “\(cube.name)” uses linked mesh “Panel”."))
        XCTAssertTrue(reason.contains("Make the mesh local in Blender first."))
        for root in [nil,source.deletingLastPathComponent()] {
            XCTAssertThrowsError(try unavailable.convert(acceptLosses:true,libraryRoot:root)) { error in
                guard case ExchangeError.invalidInput(let detail, _) = error else { return XCTFail("Expected missing mesh refusal") }
                XCTAssertEqual(detail,reason)
            }
        }
    }

    func testObjectDeltaBakeReviewFollowsTheActiveRotationMode() throws {
        var doc = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil })
        doc.objects = [cube.id:cube]
        doc.objectOrder = [cube.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [cube.id]
        doc.renderSettings.activeCameraID = nil
        let original = try BlendWriter(plan:.init(doc)).encode(), archive = try BlendArchive(original)
        let object = try archive.record(XCTUnwrap(archive.blocks.first { $0.code == "OB" }))
        func project(_ order:Int, _ key:String, _ values:[Double]) throws -> BlendProject {
            var data = original, mode = Data(), payload = Data()
            mode.blendInt(order,2)
            for value in values { try payload.blendFloat(value) }
            let start = try object.field(key,size:payload.count), rotation = try object.field("rotmode",size:2)
            data.replaceSubrange(rotation..<(rotation+2),with:mode)
            data.replaceSubrange(start..<(start+payload.count),with:payload)
            return try BlendProject(source:URL(fileURLWithPath:"Delta.blend"),data:data)
        }

        // A 180-degree turn about Z flips +X even though the base is identity.
        let halfTurn: [Double] = [0,0,0,1]
        for control in try [project(1,"dquat",halfTurn), project(0,"dquat",[-1,0,0,0]),
                            project(0,"dquat",[2,0,0,0]), project(0,"drot",[0,0,.pi])] {
            XCTAssertEqual(control.inventory.conversionLosses,[])
            XCTAssertEqual(try control.convert().objects.values.first?.transform,cube.transform)
        }
        for blocked in try [project(0,"dquat",halfTurn), project(0,"dquat",[1,0.000001,0,0]),
                            project(1,"drot",[0,0,.pi]), project(6,"drot",[0,0,.pi]),
                            project(0,"dloc",[0,1,0]), project(1,"dscale",[1,1,2])] {
            let losses = blocked.inventory.conversionLosses
            XCTAssertEqual(losses.count,1)
            let reason = try XCTUnwrap(losses.first)
            XCTAssertTrue(reason.contains("Object “\(cube.name)”") && reason.contains("Bake delta transforms"))
            XCTAssertThrowsError(try blocked.convert()) { error in
                guard case ExchangeError.unsupportedFeature(let message) = error else { return XCTFail("Expected review") }
                XCTAssertEqual(message,reason)
            }
            XCTAssertThrowsError(try blocked.convert(acceptLosses:true)) { error in
                guard case ExchangeError.invalidInput(let message, _) = error else { return XCTFail("Expected bake refusal") }
                XCTAssertEqual(message,reason)
            }
        }
    }

    func testLinkedParentBlocksConversionOnlyForAnActualObjectReference() throws {
        let doc = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil })
        let plan = BlendSavePlan(doc), source = URL(fileURLWithPath:"Parent.blend")
        let writer = BlendWriter(plan:plan)
        let parent = 9_200_001, mesh = 9_200_002, linkedObject = 9_200_003
        try writer.block("ID","ID",parent,["name":.str("OBRemote"),"lib":.i(42)])
        try writer.block("ID","ID",mesh,["name":.str("MERemote"),"lib":.i(42)])
        let remoteID = try writer.schema.record("ID",["name":.str("OBFull"),"lib":.i(42)])
        try writer.block("OB","Object",linkedObject,["id":.raw(remoteID)])
        let original = try writer.encode(), archive = try BlendArchive(original)
        let block = try archive.target(UInt64(XCTUnwrap(plan.addresses[cube.id])),scope:-1)
        let offset = try archive.record(block).field("parent",size:8)
        func project(parentAddress:Int) throws -> BlendProject {
            var data = original, ref = Data()
            ref.blendInt(parentAddress,8)
            data.replaceSubrange(offset..<(offset+8),with:ref)
            return try BlendProject(source:source,data:data)
        }
        for address in [0,42,mesh] {
            let control = try project(parentAddress:address)
            XCTAssertFalse(control.inventory.conversionLosses.contains { $0.contains("linked parent") })
            if address == 0 { XCTAssertNoThrow(try control.convert(acceptLosses:true)) }
            else { XCTAssertThrowsError(try control.convert(acceptLosses:true)) }
        }
        for (address,name) in [(parent,"Remote"),(linkedObject,"Full")] {
            let blocked = try project(parentAddress:address)
            let reason = try XCTUnwrap(blocked.inventory.conversionLosses.first { $0.contains("linked parent") })
            XCTAssertTrue(reason.hasPrefix("Object “\(cube.name)” has linked parent “\(name)”."))
            XCTAssertThrowsError(try blocked.convert())
            for root in [nil,source.deletingLastPathComponent()] {
                XCTAssertThrowsError(try blocked.convert(acceptLosses:true,libraryRoot:root)) { error in
                    guard case ExchangeError.invalidInput(let detail, _) = error else { return XCTFail("Expected parent refusal") }
                    XCTAssertEqual(detail,reason)
                }
            }
        }
    }

    func testLinkedObjectReviewCountsEquivalentAndUnnamedLibraryLabels() throws {
        let writer = BlendWriter(plan:BlendSavePlan(.makeDefault()))
        for (index,name) in ["Pine\u{301}.blend", "Piné.blend", "Other.blend"].enumerated() {
            let library = 9_200_001 + index
            try writer.block("LI","Library",library,["id":writer.id("LI" + name)])
            try writer.block("ID","ID",library+10,["name":.str("OBPanel"),"lib":.i(library)])
        }
        for index in 0..<3 {
            try writer.block("ID","ID",9_200_021+index,["name":.str("OBPanel"),"lib":.i(41+index)])
        }
        let project = try BlendProject(source:URL(fileURLWithPath:"Labels.blend"),data:writer.encode())
        let warnings = project.inventory.conversionLosses.filter { $0.contains("“Panel”") }
        XCTAssertEqual(project.inventory.resources.filter { $0.id == "OBPanel" }.count,6)
        XCTAssertEqual(warnings.count,3)
        XCTAssertTrue(warnings.contains { $0.utf8.starts(with:"2 linked object records share the label “Panel” from “Piné.blend”.".utf8) })
        XCTAssertTrue(warnings.contains { $0.hasPrefix("3 linked object records share the label “Panel”.") })
        XCTAssertTrue(warnings.contains("Linked object “Panel” from “Other.blend” stays in Blender, including any geometry and custom normals. If it is an armature, library access can copy its rest data."))
        XCTAssertThrowsError(try project.convert())
    }

    func testLinkedCollectionReviewRequiresAnActiveInstanceAndCollectionID() throws {
        let writer = BlendWriter(plan:BlendSavePlan(.makeDefault()))
        try writer.block("ID","ID",9_200_001,["name":.str("GRPanels"),"lib":.i(42)])
        try writer.block("ID","ID",9_200_002,["name":.str("OBPanel"),"lib":.i(42)])
        let archive = try BlendArchive(writer.encode())
        // A missing library descriptor still allows the source name to be shown.
        XCTAssertEqual(try archive.linkedCollectionLoss(owner:"Stand",flags:256,collection:9_200_001),
                       "Object “Stand” uses linked collection “Panels”. Instanced geometry and any custom normals stay in Blender.")
        for flags in [0,16,512] {
            XCTAssertNil(try archive.linkedCollectionLoss(owner:"Stand",flags:flags,collection:9_200_001))
        }
        for address: UInt64 in [0,42,9_200_002] {
            XCTAssertNil(try archive.linkedCollectionLoss(owner:"Stand",flags:256,collection:address))
        }
    }

    func testUnsupportedVersionAndArchitecture() throws {
        try rejected(Data("BLENDER-v410".utf8),contains:"Unsupported Blender version")
        try rejected(Data("BLENDER17-01v0600".utf8),contains:"Unsupported Blender version")
        try rejected(Data("BLENDER17-01V0503".utf8),contains:"Unsupported Blender version")
        try rejected(Data("not a project".utf8),contains:"signature")
    }

    func testMalformedHeaderAndUnknownLayout() throws {
        let project = Data("BLENDER17-01v0503".utf8)
        try rejected(project,contains:"ENDB")
        try rejected(project + Data("DATA".utf8) + Data(repeating:255,count:28))
        let end = Data("ENDB".utf8) + Data(repeating:0,count:28)
        var schema = Data("DNA1".utf8) + Data(repeating:0,count:28)
        schema[16] = 4
        schema.append(Data("SDNA".utf8))
        try rejected(project+schema+end,contains:"SDNA layout")
        try rejected(project+schema+end+Data([0]),contains:"ENDB")
        try rejected(project+schema+schema+end)
    }

    func testCompressionCannotSkipValidation() throws {
        // A gzip stream containing just the Blender 5.3 file header.
        let gzip = Data([31,139,8,0,0,0,0,0,0,255,115,242,113,245,115,113,13,50,52,215,
                         53,48,44,51,48,53,48,6,0,147,198,105,67,17,0,0,0])
        try rejected(gzip,contains:"ENDB")
        try rejected(gzip.dropLast(1),contains:"gzip")
        try rejected(gzip+gzip)
        try rejected(Data([0x28,0xb5,0x2f,0xfd,0xff]))
    }

    func testZstandardFrameLimitsAndChecksums() throws {
        // Zstandard single-segment frame, one raw block. An incomplete
        // Blender header must reach the same ENDB check as a plain file.
        let magic = Data([0x28,0xb5,0x2f,0xfd])
        let header = Data("BLENDER17-01v0503".utf8)
        let raw = Data([0x89,0,0]) + header
        let frame = magic + Data([0x20,17]) + raw
        let seek = Data([0x5e,0x2a,0x4d,0x18,0,0,0,0])
        try rejected(frame + seek,contains:"ENDB")
        try rejected(frame.dropLast(),contains:"Zstandard")
        try rejected(frame + Data([0]),contains:"Zstandard")
        try rejected(magic + Data([0,0]) + raw,contains:"Zstandard") // no size
        try rejected(magic + Data([0xa0,1,0,0,0x20]) + raw,contains:"Zstandard") // 512 MiB + 1
        try rejected(magic + Data([0x24,17]) + raw + Data(repeating:0,count:4),contains:"Zstandard")
        var frames = frame
        for _ in 0..<4095 { frames.append(seek) }
        try rejected(frames,contains:"ENDB")
        try rejected(frames + seek,contains:"Zstandard")
    }

    func testEditPlanRoundTripAndMalformedValues() throws {
        let edits = BlendChanges(sourceSHA256:"pin",values:["SCStage/frameEnd":50])
        let copy = try JSONDecoder().decode(BlendChanges.self,from:JSONEncoder().encode(edits))
        XCTAssertEqual(copy.sourceSHA256,"pin")
        XCTAssertEqual(copy.values,edits.values)
        let invalid = BlendChanges(sourceSHA256:"pin",values:["SCStage/frameEnd":.infinity])
        XCTAssertThrowsError(try JSONEncoder().encode(invalid))
    }
}

extension BlendProjectTests {
    func testSolidifyCageAndCornerLimits() throws {
        for segments: UInt32 in [1,2] {
            let sheet = MeshHandle.plane(segX:segments)
            for width in [0.0001, 0.01, 0.025, 0.1] {
                XCTAssertTrue(BlendSolidify.accepts(sheet,thickness:width))
            }
            for width in [0, -0.01, 1e-8, 0.2, .infinity, .nan] {
                XCTAssertFalse(BlendSolidify.accepts(sheet,thickness:width))
            }
            let smooth = try sheet.setFaceAttributes(faceIDs:[sheet.faces[0].id],smooth:true).get().mesh
            XCTAssertFalse(BlendSolidify.accepts(smooth,thickness:0.01))
        }
        for rim in [true,false] {
            let stack = [ModifierSpec(kind:.solidify(thickness:0.01,offset:-1,createRim:rim))]
            let factor = rim ? 6 : 2, limit = BlendLimits.evaluatedCorners / factor
            XCTAssertEqual(BlendLimits.projectedCorners(limit,modifiers:stack),limit*factor)
            XCTAssertNil(BlendLimits.projectedCorners(limit+1,modifiers:stack))
            XCTAssertNil(BlendLimits.projectedCorners(Int.max,modifiers:stack))
        }
    }
}

extension BlendProjectTests {
    func testSharedRampPositionsAreValidatedAsOneEdit() throws {
        let stops = BlendRampPositions(stops:[("low",0.125),("high",0.75)])
        for edits: [String:Double] in [[:], ["other":42], ["low":0], ["high":1],
                                       ["low":0.8,"high":0.9], ["high":0.1,"low":0.05]] {
            try stops.validate(edits)
        }
        for edits: [String:Double] in [["low":0.75], ["high":0.125], ["low":0.9,"high":0.8],
                                       ["low":-0.01], ["high":1.01], ["high":.nan], ["low":.infinity]] {
            XCTAssertThrowsError(try stops.validate(edits))
        }
    }

    func testSharedRampPreservesStopIdentityAtBlenderPrecision() throws {
        let stops = BlendRampPositions(stops:[("low",0.5),("high",0.75)])
        let next = Double(Float(0.5).nextUp)
        try stops.validate(["high":next])
        XCTAssertThrowsError(try stops.validate(["high":Double(0.5).nextUp])) { error in
            XCTAssertTrue(error.localizedDescription.contains("strictly ordered"))
        }
        XCTAssertThrowsError(try stops.validate(["low":0.25,"high":0.250000001]))
    }

    func testSharedRampMidpointChecksBothNeighborsAfterTheWholeEdit() throws {
        let stops = BlendRampPositions(stops:[("low",0.125),("middle",0.4375),("high",0.75)])
        try stops.validate([:])
        try stops.validate(["middle":0.5])
        try stops.validate(["low":0.5625,"middle":0.625,"high":0.875])
        try stops.validate(["low":0,"middle":0.0625,"high":0.25])
        try stops.validate(["low":Double(Float(0.4375).nextDown),"high":Double(Float(0.4375).nextUp)])
        for edits: [String:Double] in [
            ["middle":0.125], ["middle":0.75], ["middle":0.1], ["middle":0.8],
            ["low":0.5], ["high":0.375], ["middle":.nan], ["middle":.infinity],
            ["low":Double(0.4375).nextDown], ["high":Double(0.4375).nextUp],
            ["low":0.5,"middle":0.500000001], ["middle":0.625,"high":0.625000001]
        ] {
            XCTAssertThrowsError(try stops.validate(edits))
        }
    }

    // Settings and linear colors from blend_shared_materials.py. Source-copy
    // validation has already checked the topology, ranges and raw Float order.
    private func sharedGrain(detail: Double = 2, lacunarity: Double = 2, distortion: Double = 0,
                             positions: [Double] = [0.125,0.4375,0.75]) -> BlendSharedNoiseGraph {
        var colors: [SIMD4<Double>] = [[0.03125,0.125,0.25,1],[0.875,0.5,0.125,1]]
        if positions.count == 3 { colors.insert([0.25,0.75,0.5,1],at:1) }
        let stops = zip(positions,colors).map { BlendSharedNoiseGraph.Stop(position:$0,color:$1) }
        return .init(owner:"MAShared Grain",address:42,uvMap:"UVMap",
            coordinates:.init(id:1,name:"Coordinates"),grain:.init(id:2,name:"Renamed Noise"),
            palette:.init(id:3,name:"Palette"),mix:.init(id:4,name:"Color Mix"),
            principled:.init(id:5,name:"Surface"),output:.init(id:6,name:"Output"),
            noise:.init(scale:3.25,roughness:0.375,detail:detail,lacunarity:lacunarity,distortion:distortion),
            stops:stops,factor:0.25,colorB:[0.75,0.5,0.25,1])
    }

    func testSharedNoiseDistinguishesFixedInputsWithoutRounding() throws {
        try sharedGrain(positions:[0.125,0.75]).validateMeasuredInputs()
        try sharedGrain().validateMeasuredInputs()
        let adjacent = Double(Float(2).nextUp)
        let small = Double(Float(1e-8))
        let changes: [(BlendSharedNoiseGraph,BlendSharedNoiseGraph.Unsupported)] = [
            (sharedGrain(detail:2.125),.detail(2.125)),
            (sharedGrain(detail:adjacent),.detail(adjacent)),
            (sharedGrain(lacunarity:1.5),.lacunarity(1.5)),
            (sharedGrain(lacunarity:adjacent),.lacunarity(adjacent)),
            (sharedGrain(distortion:0.25),.distortion(0.25)),
            (sharedGrain(distortion:small),.distortion(small))
        ]
        for (source,issue) in changes {
            XCTAssertThrowsError(try source.validateMeasuredInputs()) {
                XCTAssertEqual($0 as? BlendSharedNoiseGraph.Unsupported,issue)
            }
        }
    }

    func testSharedNoiseSamplingBoundsDoNotNarrowArchiveEdits() throws {
        try sharedGrain(positions:[0,1e-9,2e-9]).validateMeasuredInputs()
        for (positions,index) in [([0,5e-10],1),([0,5e-10,0.75],1),([0,1e-9,1.5e-9],2)] {
            let source = sharedGrain(positions:positions)
            let archive = BlendRampPositions(stops:source.stops.enumerated().map { ("stop/\($0.offset)",$0.element.position) })
            try archive.validate([:])
            try archive.validate(["stop/0":1e-10])
            XCTAssertThrowsError(try source.validateMeasuredInputs()) {
                XCTAssertEqual($0 as? BlendSharedNoiseGraph.Unsupported,.stopSpacing(upperIndex:index))
            }
        }
    }
}
