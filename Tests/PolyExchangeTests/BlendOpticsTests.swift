import Foundation
import PolyCore
@testable import PolyExchange
import XCTest

final class BlendOpticsTests: XCTestCase {
    private func source() throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeDefault()
        let root = doc.rootCollectionID
        let stand = SceneObject(name:"Stand",collectionID:root,
            transform:.init(translation:[1,2,3],rotation:Quatd.fromEulerXYZDegrees([5,15,25])),kind:.empty)
        let placement = Transform(translation:[2,-1,7],rotation:Quatd.fromEulerXYZDegrees([18,23,71]),scale:[1,1.5,2])
        let ortho = SceneObject(name:"Plan",collectionID:root,parentID:stand.id,transform:placement,
            kind:.camera(.init(projection:.orthographic(width:7.5),nearClip:0.2,farClip:300)))
        let spot = SceneObject(name:"Spot",collectionID:root,parentID:stand.id,transform:placement,
            kind:.light(.init(kind:.spot(innerConeDegrees:24,outerConeDegrees:32),color:[0.25,0.5,1],intensity:3)))
        let area = SceneObject(name:"Bounce",collectionID:root,parentID:stand.id,transform:placement,
            kind:.light(.init(kind:.area(width:1.5,height:2.25),intensity:14)))
        let point = SceneObject(name:"Practical",collectionID:root,parentID:stand.id,transform:placement,
            kind:.light(.init(kind:.point,intensity:123,range:12,castsShadows:false)))
        for object in [stand,ortho,spot,area,point] {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[root]?.objectIDs.append(object.id)
        }
        doc.renderSettings.activeCameraID = ortho.id
        doc.renderSettings.width = 600
        doc.renderSettings.height = 900
        return doc
    }

    func testCompactVerticalFrameCameraAndLampRoundTrip() throws {
        let original = try source()
        let report = BlendSave.preflight(snapshot:original)
        XCTAssertTrue(report.errors.isEmpty)
        let bytes = try BlendWriter(plan:.init(original)).encode()
        let project = try BlendProject(source:URL(fileURLWithPath:"Study.blend"),data:bytes)
        XCTAssertThrowsError(try project.convert())
        let converted = try project.convert(acceptLosses:true)
        XCTAssertEqual(converted.renderSettings.width,600)
        XCTAssertEqual(converted.renderSettings.height,900)
        let active = try XCTUnwrap(converted.renderSettings.activeCameraID)
        XCTAssertEqual(converted.objects[active]?.name,"Plan")
        for obj in original.objects.values {
            let new = try XCTUnwrap(converted.objects.values.first { $0.name == obj.name })
            XCTAssertEqual(new.parentID.flatMap { converted.objects[$0]?.name },
                           obj.parentID.flatMap { original.objects[$0]?.name })
            for i in 0..<4 {
                for j in 0..<4 {
                    XCTAssertEqual(new.transform.matrix[i][j],obj.transform.matrix[i][j],accuracy:1e-5,obj.name)
                }
            }
            if let old = obj.kind.cameraData {
                let cam = try XCTUnwrap(new.kind.cameraData)
                XCTAssertEqual(old.projection,cam.projection)
                XCTAssertEqual(old.nearClip,cam.nearClip,accuracy:1e-6)
                XCTAssertEqual(old.farClip,cam.farClip,accuracy:1e-6)
            }
            if let old = obj.kind.lightData {
                let lamp = try XCTUnwrap(new.kind.lightData)
                XCTAssertEqual(old.intensity,lamp.intensity)
                XCTAssertEqual(old.range,lamp.range)
                XCTAssertEqual(old.castsShadows,lamp.castsShadows)
                for i in 0..<3 { XCTAssertEqual(old.color[i],lamp.color[i],accuracy:1e-6) }
                if case .spot(let inner,let outer) = lamp.kind {
                    XCTAssertEqual(obj.name,"Spot")
                    XCTAssertEqual(inner,24,accuracy:1e-5)
                    XCTAssertEqual(outer,32,accuracy:1e-5)
                } else { XCTAssertEqual(old.kind,lamp.kind) }
            }
        }
    }

    func testBadProjectionAndLampPayloadsRefused() throws {
        let bytes = try BlendWriter(plan:.init(source())).encode()
        let file = try BlendArchive(bytes)
        let path = URL(fileURLWithPath:"Study.blend")
        for (code,key) in [("CA","clipend"),("CA","sensor_x"),("CA","type"),("LA","energy_new"),("LA","type")] {
            var damaged = bytes
            let block = try XCTUnwrap(file.blocks.first { $0.code == code })
            let start = try file.record(block).field(key)
            if key == "type" { damaged[start] = 100 }
            else if key == "energy_new" { damaged.replaceSubrange(start..<(start+4),with:[0,0,192,127]) }
            else { damaged.replaceSubrange(start..<(start+4),with:[0,0,0,0]) }
            let project = try BlendProject(source:path,data:damaged)
            XCTAssertThrowsError(try project.convert(acceptLosses:true),key)
        }
    }

    func testInitialCompactSchemaRemainsPinned() {
        XCTAssertEqual(BlendLimits.hash(BlendSchema.firstProfile.data),
            "30bbfc97be079d8c1e40d06700bd7b8ddbcd7053ef34cb13c6bc13ffabe5d7ce")
    }
}
